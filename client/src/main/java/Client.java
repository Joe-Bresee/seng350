import Demo.BrokerRegistryPrx;
import Demo.BusNotificationObserverPrx;
import Demo.NotificationSubjectPrx;
import com.zeroc.Ice.ObjectAdapter;
import com.zeroc.Ice.ObjectPrx;
import com.zeroc.Ice.Util;

import java.io.BufferedWriter;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.time.LocalDateTime;
import java.util.Locale;

public class Client {
    public static void main(String[] args) throws Exception {
        if (args.length < 4) {
            System.err.println("Usage: Client <busId> <imageCount> <frequencyMs> <criticalPercentage> [metricsCsv]");
            return;
        }

        String busId = args[0];
        int imageCount = Integer.parseInt(args[1]);
        int frequencyMs = Integer.parseInt(args[2]);
        int criticalPercentage = Integer.parseInt(args[3]);
        validateArguments(imageCount, frequencyMs, criticalPercentage);
        Path metricsPath = args.length > 4 ? Paths.get(args[4]) : null;

        try (com.zeroc.Ice.Communicator communicator =
                     Util.initialize(new String[0], "client.cfg")) {
            BrokerRegistryPrx registry = BrokerRegistryPrx.checkedCast(
                    communicator.propertyToProxy("BrokerRegistry.Proxy"));
            if (registry == null) {
                throw new IllegalStateException("BrokerRegistry.Proxy is not configured");
            }
            NotificationSubjectPrx notificationSubject = registry.resolveServer("central");
            if (notificationSubject == null) {
                throw new IllegalStateException("Central server is not registered with the broker");
            }

            BusNotificationSubscriber subscriber = new BusNotificationSubscriber();
            ObjectAdapter adapter = communicator.createObjectAdapterWithEndpoints(
                    "Callback", "tcp -p 0");
            ObjectPrx objectPrx = adapter.add(
                    subscriber, Util.stringToIdentity("BusNotificationSubscriber"));
            adapter.activate();
            BusNotificationObserverPrx observer =
                    BusNotificationObserverPrx.uncheckedCast(objectPrx);

            boolean subscribed = false;
            try {
                notificationSubject.subscribe(observer, busId);
                subscribed = true;
                long totalNanos = 0;
                long successfulMessages = 0;
                long previousLatencyNanos = -1;
                long batchStart = System.nanoTime();

                try (BufferedWriter metrics = openMetrics(metricsPath)) {
                    if (metrics != null) {
                        metrics.write("bus_id,sequence,latency_ms,jitter_ms,success,"
                                + "throughput_msg_per_sec,success_rate");
                        metrics.newLine();
                    }
                    for (int i = 0; i < imageCount; i++) {
                        String tag = i < imageCount * criticalPercentage / 100
                                ? "CRITICAL" : "GENERALINTEREST";
                        byte[] image = ScreenshotCapture.capture(busId, i + 1);
                        Demo.ImageMessage message = new Demo.ImageMessage(
                                busId, tag, LocalDateTime.now().toString(), image);
                        long sendStart = System.nanoTime();
                        boolean success = true;
                        try {
                            notificationSubject.sendMessage(message);
                        } catch (Exception exception) {
                            success = false;
                            System.err.printf("Send failed: bus=%s sequence=%d error=%s%n",
                                    busId, i + 1, exception.getMessage());
                        }
                        long latencyNanos = System.nanoTime() - sendStart;
                        long jitterNanos = previousLatencyNanos < 0
                                ? 0 : Math.abs(latencyNanos - previousLatencyNanos);
                        previousLatencyNanos = latencyNanos;
                        if (success) {
                            totalNanos += latencyNanos;
                            successfulMessages++;
                        }
                        if (metrics != null) {
                            writeMetric(metrics, busId, i + 1, latencyNanos, jitterNanos,
                                    success, successfulMessages, i + 1,
                                    System.nanoTime() - batchStart);
                        }
                        System.out.printf(Locale.ROOT, "sent=%d tag=%s latencyMs=%.3f success=%s%n",
                                i + 1, tag, latencyNanos / 1_000_000.0, success);
                        if (frequencyMs > 0) {
                            Thread.sleep(frequencyMs);
                        }
                    }
                }

                double elapsedSeconds = (System.nanoTime() - batchStart) / 1_000_000_000.0;
                double averageLatencyMs = successfulMessages == 0 ? 0
                        : totalNanos / 1_000_000.0 / successfulMessages;
                System.out.printf(Locale.ROOT, "Client summary: bus=%s messages=%d successful=%d successRate=%.4f "
                                + "averageSendLatencyMs=%.3f throughput=%.2f msg/sec%n",
                        busId, imageCount, successfulMessages,
                        (double) successfulMessages / imageCount, averageLatencyMs,
                        successfulMessages / elapsedSeconds);
                if (criticalPercentage > 0) {
                    subscriber.awaitNotification(500);
                }
            } finally {
                try {
                    if (subscribed) {
                        notificationSubject.unsubscribe(busId, observer);
                    }
                } catch (Exception exception) {
                    System.err.println("Unable to unsubscribe through central server: "
                            + exception.getMessage());
                } finally {
                    registry.unregisterClient(busId, observer);
                }
            }
        }
    }

    private static void validateArguments(int imageCount, int frequencyMs, int criticalPercentage) {
        if (imageCount < 1 || frequencyMs < 0
                || criticalPercentage < 0 || criticalPercentage > 100) {
            throw new IllegalArgumentException(
                    "imageCount must be positive, frequencyMs non-negative, and criticalPercentage 0-100");
        }
    }

    private static BufferedWriter openMetrics(Path metricsPath) throws IOException {
        if (metricsPath == null) {
            return null;
        }
        Path parent = metricsPath.toAbsolutePath().getParent();
        if (parent != null) {
            Files.createDirectories(parent);
        }
        return Files.newBufferedWriter(metricsPath);
    }

    private static void writeMetric(BufferedWriter writer, String busId, int sequence,
                                    long latencyNanos, long jitterNanos, boolean success,
                                    long successfulMessages, int attemptedMessages, long elapsedNanos)
            throws IOException {
        double elapsedSeconds = elapsedNanos / 1_000_000_000.0;
        double throughput = elapsedSeconds == 0 ? 0 : successfulMessages / elapsedSeconds;
        writer.write(String.format(Locale.ROOT, "%s,%d,%.6f,%.6f,%d,%.6f,%.6f", busId, sequence,
                latencyNanos / 1_000_000.0, jitterNanos / 1_000_000.0, success ? 1 : 0,
                throughput, (double) successfulMessages / attemptedMessages));
        writer.newLine();
    }
}
