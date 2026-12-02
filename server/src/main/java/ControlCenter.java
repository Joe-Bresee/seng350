import com.zeroc.Ice.Current;
import Demo.BrokerRegistryPrx;
import Demo.BusNotificationObserverPrx;
import Demo.ClientRegistration;

import java.io.IOException;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.atomic.AtomicInteger;

public class ControlCenter implements Demo.NotificationSubject {
    private final BrokerRegistryPrx registry;
    private final ImageStorage imageStorage;
    private final CriticalityProcessor criticalityProcessor = new CriticalityProcessor();
    private final AtomicInteger processedMessages = new AtomicInteger();

    public ControlCenter(BrokerRegistryPrx registry) {
        this.registry = registry;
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
    public void sendMessage(Demo.ImageMessage message, Current current) {
        validateMessage(message);
        try {
            imageStorage.store(message);
        } catch (IOException exception) {
            System.err.println("Unable to archive image from " + message.busId
                    + ": " + exception.getMessage());
            throw new IllegalStateException("Unable to archive incoming image", exception);
        }

        CriticalityProcessor.EventTag tag = criticalityProcessor.determineTag(message.tag);
        if (tag == CriticalityProcessor.EventTag.GENERALINTEREST) {
            notifyClients("GENERALINTEREST from " + message.busId, null);
        } else if (tag == CriticalityProcessor.EventTag.CRITICAL) {
            notifyClients("ACTION for " + message.busId, message.busId);
        }
        int count = processedMessages.incrementAndGet();
        if (count % 100 == 0) {
            System.out.println("Processed messages: " + count);
        }
    }

    private void notifyClients(String message, String targetBusId) {
        for (ClientRegistration client : registry.listClients()) {
            if (targetBusId == null || targetBusId.equals(client.busId)) {
                notifyObserver(client.busId, client.observer, message);
            }
        }
    }

    private void notifyObserver(String busId, BusNotificationObserverPrx observer, String message) {
        try {
            CompletableFuture<Void> notification = observer.notifyCallbackAsync(message);
            notification.whenComplete((ignored, failure) -> {
                if (failure != null) {
                    System.err.println("Removing unreachable observer " + busId + ": "
                            + failure.getMessage());
                    try {
                        registry.unregisterClient(busId, observer);
                    } catch (RuntimeException exception) {
                        System.err.println("Unable to remove unreachable observer " + busId + ": "
                                + exception.getMessage());
                    }
                }
            });
        } catch (RuntimeException exception) {
            System.err.println("Unable to notify observer " + busId + ": "
                    + exception.getMessage());
            registry.unregisterClient(busId, observer);
        }
    }

    private static void validateMessage(Demo.ImageMessage message) {
        if (message == null || message.busId == null || message.tag == null
                || message.timestamp == null || message.image == null || message.image.length == 0) {
            throw new IllegalArgumentException("Image message fields must be present and image data non-empty");
        }
    }
}
