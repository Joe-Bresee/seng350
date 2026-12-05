import com.zeroc.Ice.Current;
import Demo.BrokerRegistryPrx;
import Demo.BusNotificationObserverPrx;
import Demo.ClientRegistration;
import Demo.DisplayRegistration;

import java.io.IOException;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;

public class ControlCenter implements Demo.NotificationSubject {
    private static final long CALLBACK_TIMEOUT_SECONDS = 10;
    private static final int DEFAULT_MAX_IN_FLIGHT_CALLBACKS = 20_000;

    private final BrokerRegistryPrx registry;
    private final ImageStorage imageStorage;
    private final AlertModelStore alertModel;
    private final OCCAlertView alertView;
    private final CriticalityProcessor criticalityProcessor = new CriticalityProcessor();
    private final AtomicInteger processedMessages = new AtomicInteger();
    private final Semaphore callbackPermits = new Semaphore(maxInFlightCallbacks());

    public ControlCenter(BrokerRegistryPrx registry, AlertModelStore alertModel, OCCAlertView alertView) {
        this.registry = registry;
        this.alertModel = alertModel;
        this.alertView = alertView;
        imageStorage = new ImageStorage(Paths.get(
                System.getProperty("storage.root", "storage")));
    }

    @Override
    public void subscribe(BusNotificationObserverPrx observer, String busId, Current current) {
        registry.registerClient(busId, observer);
    }

    @Override
    public void unsubscribe(String busId, BusNotificationObserverPrx observer, Current current) {
        registry.unregisterClient(busId, observer);
    }

    @Override
    public String[] getState(Current current) {
        return Arrays.stream(registry.listClients())
                .map(client -> client.busId)
                .toArray(String[]::new);
    }

    @Override
    public Demo.IngestReceipt sendMessage(Demo.ImageMessage message, Current current) {
        validateMessage(message);
        CriticalityProcessor.EventTag tag = criticalityProcessor.determineTag(message.tag);
        try {
            imageStorage.store(message);
        } catch (IOException exception) {
            System.err.println("Unable to archive image from " + message.busId
                    + ": " + exception.getMessage());
            throw new IllegalStateException("Unable to archive incoming image", exception);
        }

        int notificationsExpected = 0;
        int notificationsDelivered = 0;
        int notificationsQueued = 0;
        if (tag != CriticalityProcessor.EventTag.NORMAL) {
            Demo.Alert alert = alertFor(message, tag);
            Demo.NotificationReceipt notificationReceipt = handleAlert(alert);
            notificationsExpected = notificationReceipt.expected;
            notificationsDelivered = notificationReceipt.delivered;
            notificationsQueued = notificationReceipt.queued;
        }

        int count = processedMessages.incrementAndGet();
        if (count % 100 == 0) {
            System.out.println("Processed messages: " + count);
        }
        return new Demo.IngestReceipt(message.messageId, true,
            System.currentTimeMillis(), notificationsExpected, notificationsDelivered,
            notificationsQueued);
    }

    public Demo.NotificationReceipt handleAlert(Demo.Alert alert, Current current) {
        return handleAlert(alert);
    }

    private Demo.NotificationReceipt handleAlert(Demo.Alert alert) {
        alertModel.record(alert);
        alertView.displayAlert(alert, null);
        notifyDisplays(alert);

        if ("GENERALINTEREST".equals(alert.tag)) {
            return enqueueClientNotifications("GENERALINTEREST from " + alert.busId, null);
        }
        if ("CRITICAL".equals(alert.tag)) {
            return notifyClientsSynchronously("ACTION for " + alert.busId, alert.busId);
        }
        if ("RISK".equals(alert.tag)) {
            return notifyClientsSynchronously("RISK for " + alert.busId, alert.busId);
        }
        throw new IllegalArgumentException("Unsupported alert tag: " + alert.tag);
    }

    private void notifyDisplays(Demo.Alert alert) {
        for (DisplayRegistration display : registry.listDisplays()) {
            if (!callbackPermits.tryAcquire()) {
                continue;
            }
            try {
                display.view.displayAlertAsync(alert).whenComplete((ignored, failure) -> {
                    callbackPermits.release();
                    if (failure != null) {
                        System.err.println("Unable to notify OCC display " + display.displayId
                                + ": " + failure);
                        removeUnreachableDisplay(display);
                    }
                });
            } catch (RuntimeException exception) {
                callbackPermits.release();
                System.err.println("Unable to notify OCC display " + display.displayId + ": "
                        + exception);
                removeUnreachableDisplay(display);
            }
        }
    }

    private void removeUnreachableDisplay(DisplayRegistration display) {
        try {
            registry.unregisterDisplay(display.displayId, display.view);
        } catch (RuntimeException exception) {
            System.err.println("Unable to remove unreachable OCC display " + display.displayId + ": "
                    + exception.getMessage());
        }
    }

    private Demo.NotificationReceipt enqueueClientNotifications(String message, String targetBusId) {
        ClientRegistration[] clients = registry.listClients();
        int expected = 0;
        int queued = 0;
        for (ClientRegistration client : clients) {
            if (targetBusId != null && !targetBusId.equals(client.busId)) {
                continue;
            }
            expected++;
            if (!callbackPermits.tryAcquire()) {
                continue;
            }
            try {
                CompletableFuture<Void> notification = client.observer.notifyCallbackAsync(message);
                queued++;
                notification.whenComplete((ignored, failure) -> {
                    callbackPermits.release();
                    if (failure != null) {
                        System.err.println("Unable to notify observer " + client.busId + ": "
                                + failure);
                        removeUnreachableClient(client);
                    }
                });
            } catch (RuntimeException exception) {
                callbackPermits.release();
                System.err.println("Unable to enqueue observer notification for " + client.busId
                        + ": " + exception);
                removeUnreachableClient(client);
            }
        }
        return new Demo.NotificationReceipt(expected, 0, queued);
    }

    private Demo.NotificationReceipt notifyClientsSynchronously(String message, String targetBusId) {
        ClientRegistration[] clients = registry.listClients();
        int expected = 0;
        int delivered = 0;
        for (ClientRegistration client : clients) {
            if (targetBusId != null && !targetBusId.equals(client.busId)) {
                continue;
            }
            expected++;
            try {
                client.observer.notifyCallbackAsync(message)
                        .get(CALLBACK_TIMEOUT_SECONDS, TimeUnit.SECONDS);
                delivered++;
            } catch (InterruptedException exception) {
                Thread.currentThread().interrupt();
                System.err.println("Interrupted notifying observer " + client.busId);
                break;
            } catch (java.util.concurrent.ExecutionException | TimeoutException
                     | RuntimeException exception) {
                System.err.println("Unable to notify observer " + client.busId + ": "
                        + exception);
                removeUnreachableClient(client);
            }
        }
        return new Demo.NotificationReceipt(expected, delivered, 0);
    }

    private void removeUnreachableClient(ClientRegistration client) {
        try {
            registry.unregisterClient(client.busId, client.observer);
        } catch (RuntimeException exception) {
            System.err.println("Unable to remove unreachable observer " + client.busId + ": "
                    + exception.getMessage());
        }
    }

    private static Demo.Alert alertFor(Demo.ImageMessage message, CriticalityProcessor.EventTag tag) {
        return new Demo.Alert(message.messageId, message.busId, tag.name(),
                tag.name() + " event from bus " + message.busId,
                message.timestamp);
    }

    private static void validateMessage(Demo.ImageMessage message) {
        if (message == null || message.messageId == null || message.messageId.isEmpty()
                || message.busId == null || message.tag == null
                || message.timestamp == null || message.image == null || message.image.length == 0) {
            throw new IllegalArgumentException(
                    "Image message fields must be present and image data non-empty");
        }
    }

    private static int maxInFlightCallbacks() {
        int configured = Integer.getInteger("notification.max.inflight",
                DEFAULT_MAX_IN_FLIGHT_CALLBACKS);
        if (configured < 1) {
            throw new IllegalArgumentException("notification.max.inflight must be positive");
        }
        return configured;
    }
}
