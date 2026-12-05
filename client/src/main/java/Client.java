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
import java.util.UUID;

public class Client {
    public static void main(String[] args) throws Exception {
        if (args.length < 4) {
            System.err.println("Usage: Client <busId> <imageCount> <frequencyMs> "
                    + "<criticalPercentage> [metricsCsv] [startSignalFile] "
                    + "[riskPercentage] [completionSignalFile] [normalPercentage]");
            return;
        }

        String busId = args[0];
        int imageCount = Integer.parseInt(args[1]);
        int frequencyMs = Integer.parseInt(args[2]);
        int criticalPercentage = Integer.parseInt(args[3]);
        int riskPercentage = args.length > 6 ? Integer.parseInt(args[6]) : 0;
        String completionSignalFile = args.length > 7 ? args[7] : null;
        int normalPercentage = args.length > 8 ? Integer.parseInt(args[8]) : 0;
        validateArguments(busId, imageCount, frequencyMs, criticalPercentage, riskPercentage,
            normalPercentage);
        Path metricsPath = args.length > 4 && !args[4].isEmpty() ? Paths.get(args[4]) : null;
        String startSignalFile = args.length > 5 ? args[5] : null;
        resetMetricsFiles(metricsPath);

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
            String callbackEndpoint = callbackEndpoint();
            ObjectAdapter adapter = communicator.createObjectAdapterWithEndpoints(
                    "Callback", callbackEndpoint);
            ObjectPrx objectPrx = adapter.add(
                    subscriber, Util.stringToIdentity("BusNotificationSubscriber"));
            adapter.activate();
            BusNotificationObserverPrx observer =
                    BusNotificationObserverPrx.uncheckedCast(objectPrx);

            boolean subscribed = false;
            try {
                notificationSubject.subscribe(observer, busId);
                subscribed = true;
                System.out.println("Client ready: bus=" + busId);
                awaitStartSignal(startSignalFile);

                long batchStart = System.nanoTime();
                long archivedMessages = 0;
                long notificationExpected = 0;
                long notificationQueued = 0;
                long targetedNotificationExpected = 0;
                long targetedNotificationDelivered = 0;
                long generalInterestExpected = 0;
                long generalInterestQueued = 0;
                long criticalAlerts = 0;
                long riskAlerts = 0;
                long normalMessages = 0;
                double meanLatencyMs = 0;
                double latencyM2 = 0;
                long samples = 0;
                double previousLatencyMs = 0;

                try (BufferedWriter metrics = openMetrics(metricsPath)) {
                    if (metrics != null) {
                        metrics.write("bus_id,sequence,message_id,tag,latency_ms,"
                                + "jitter_ms,archive_success,notification_expected,"
                                + "notification_delivered,notification_queued,notification_success,"
                                + "throughput_msg_per_sec,archive_success_rate");
                        metrics.newLine();
                    }

                    for (int i = 0; i < imageCount; i++) {
                        String tag = eventTag(i, imageCount, criticalPercentage, riskPercentage,
                            normalPercentage);
                        String messageId = busId + "-" + UUID.randomUUID();
                        byte[] image = ScreenshotCapture.capture(busId, i + 1);
                        Demo.ImageMessage message = new Demo.ImageMessage(
                                messageId, busId, tag, LocalDateTime.now().toString(), image);

                        long sendStart = System.nanoTime();
                        Demo.IngestReceipt receipt = null;
                        try {
                            receipt = notificationSubject.sendMessage(message);
                        } catch (Exception exception) {
                            System.err.printf(Locale.ROOT,
                                    "Send failed: bus=%s sequence=%d error=%s: %s%n",
                                    busId, i + 1, exception.getClass().getSimpleName(),
                                    exception.getMessage());
                        }
                        long latencyNanos = System.nanoTime() - sendStart;
                        boolean archived = receipt != null && receipt.archived;
                        boolean receiptValid = receipt != null;
                        int expected = receipt == null ? 0 : receipt.notificationsExpected;
                        int delivered = receipt == null ? 0 : receipt.notificationsDelivered;
                        int queued = receipt == null ? 0 : receipt.notificationsQueued;
                        if (receipt != null && (!messageId.equals(receipt.messageId)
                            || expected < 0 || delivered < 0 || delivered > expected
                            || queued < 0 || queued > expected
                            || ("GENERALINTEREST".equals(tag) && delivered != 0)
                            || (!"GENERALINTEREST".equals(tag) && queued != 0))) {
                            archived = false;
                            receiptValid = false;
                            System.err.printf(Locale.ROOT,
                                    "Invalid ingestion acknowledgement: bus=%s sequence=%d%n",
                                    busId, i + 1);
                        }

                        double latencyMs = latencyNanos / 1_000_000.0;
                        samples++;
                        double delta = latencyMs - meanLatencyMs;
                        meanLatencyMs += delta / samples;
                        latencyM2 += delta * (latencyMs - meanLatencyMs);
                        double jitterMs = samples == 1
                                ? 0 : Math.abs(latencyMs - previousLatencyMs);
                        previousLatencyMs = latencyMs;

                        if (archived) {
                            archivedMessages++;
                        }
                        notificationExpected += expected;
                        notificationQueued += queued;
                        if ("GENERALINTEREST".equals(tag)) {
                            generalInterestExpected += expected;
                            generalInterestQueued += queued;
                        } else if ("CRITICAL".equals(tag)) {
                            criticalAlerts++;
                            targetedNotificationExpected += expected;
                            targetedNotificationDelivered += delivered;
                        } else if ("RISK".equals(tag)) {
                            riskAlerts++;
                            targetedNotificationExpected += expected;
                            targetedNotificationDelivered += delivered;
                        } else if ("NORMAL".equals(tag)) {
                            normalMessages++;
                        }

                        long elapsedNanos = System.nanoTime() - batchStart;
                        if (metrics != null) {
                            writeMetric(metrics, busId, i + 1, messageId, tag, latencyMs,
                                    jitterMs, archived, receiptValid && delivered == expected,
                                    expected, delivered, queued,
                                    archivedMessages, i + 1, elapsedNanos);
                        }
                        if (!Boolean.getBoolean("benchmark.quiet")) {
                            System.out.printf(Locale.ROOT,
                                    "sent=%d tag=%s latencyMs=%.3f archived=%s notifications=%d/%d%n",
                                    i + 1, tag, latencyMs, archived, delivered, expected);
                        }
                        if (frequencyMs > 0) {
                            Thread.sleep(frequencyMs);
                        }
                    }
                }

                long batchEnd = System.nanoTime();
                System.out.println("Client workload finished: bus=" + busId);
                awaitStartSignal(completionSignalFile);
                awaitNotificationDrain();
                writeNotificationSummary(metricsPath, busId, subscriber);

                double elapsedSeconds = (batchEnd - batchStart) / 1_000_000_000.0;
                double throughput = elapsedSeconds == 0 ? 0 : archivedMessages / elapsedSeconds;
                double targetedNotificationDeliveryRate = targetedNotificationExpected == 0 ? 1
                        : (double) targetedNotificationDelivered / targetedNotificationExpected;
                double jitterStdDevMs = Math.sqrt(latencyM2 / Math.max(1, samples));
                System.out.printf(Locale.ROOT,
                        "Client summary: bus=%s messages=%d archived=%d archiveSuccessRate=%.4f "
                        + "notificationExpected=%d notificationQueued=%d "
                        + "targetedNotificationDelivered=%d "
                        + "targetedNotificationDeliveryRate=%.4f "
                        + "generalInterestExpected=%d generalInterestQueued=%d "
                        + "generalInterestNotificationsReceived=%d "
                        + "criticalActionsReceived=%d riskNotificationsReceived=%d "
                        + "criticalAlerts=%d riskAlerts=%d "
                    + "normalMessages=%d "
                                + "meanAcknowledgementLatencyMs=%.3f latencyStdDevMs=%.3f "
                                + "throughput=%.2f msg/sec%n",
                        busId, imageCount, archivedMessages,
                        (double) archivedMessages / imageCount, notificationExpected,
                        notificationQueued, targetedNotificationDelivered,
                        targetedNotificationDeliveryRate, generalInterestExpected,
                        generalInterestQueued, subscriber.generalInterestReceived(),
                        subscriber.criticalActionsReceived(), subscriber.riskAlertsReceived(),
                        criticalAlerts, riskAlerts, normalMessages,
                        meanLatencyMs,
                        jitterStdDevMs, throughput);

                boolean workloadSuccessful = archivedMessages == imageCount
                        && targetedNotificationDelivered == targetedNotificationExpected
                        && generalInterestQueued == generalInterestExpected;
                System.out.println("Client complete: bus=" + busId);
                if (!workloadSuccessful) {
                    throw new IllegalStateException(
                            "Workload had archive or notification delivery failures");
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

    private static void validateArguments(String busId, int imageCount, int frequencyMs,
                                          int criticalPercentage, int riskPercentage,
                                          int normalPercentage) {
        if (busId == null || !busId.matches("[A-Za-z0-9._-]+")
                || ".".equals(busId) || "..".equals(busId)
                || imageCount < 1 || frequencyMs < 0
                || criticalPercentage < 0 || criticalPercentage > 100
                || riskPercentage < 0 || riskPercentage > 100
                || normalPercentage < 0 || normalPercentage > 100
                || criticalPercentage + riskPercentage + normalPercentage > 100) {
            throw new IllegalArgumentException(
                    "imageCount must be positive, frequencyMs non-negative, and critical/risk/normal "
                        + "percentages must be non-negative and total at most 100");
        }
    }

    private static String callbackEndpoint() {
        String portValue = System.getProperty("client.callback.port");
        String host = System.getProperty("client.callback.host");
        if (portValue == null) {
            return "tcp -p 0";
        }
        int port;
        try {
            port = Integer.parseInt(portValue);
        } catch (NumberFormatException exception) {
            throw new IllegalArgumentException("client.callback.port must be a valid port", exception);
        }
        if (port < 1 || port > 65535) {
            throw new IllegalArgumentException("client.callback.port must be between 1 and 65535");
        }
        if (host == null || host.isBlank() || !host.matches("[A-Za-z0-9._-]+")) {
            throw new IllegalArgumentException(
                    "client.callback.host must be set to a reachable host when using a fixed port");
        }
        return "tcp -h " + host + " -p " + port;
    }

    private static String eventTag(int sequence, int count,
                                   int criticalPercentage, int riskPercentage,
                                   int normalPercentage) {
        int criticalCount = (int) ((long) count * criticalPercentage / 100);
        int riskCount = (int) ((long) count * riskPercentage / 100);
        int normalCount = (int) ((long) count * normalPercentage / 100);
        int generalInterestCount = count - criticalCount - riskCount - normalCount;
        if (sequence < generalInterestCount) {
            return "GENERALINTEREST";
        }
        if (sequence < generalInterestCount + normalCount) {
            return "NORMAL";
        }
        if (sequence < generalInterestCount + normalCount + riskCount) {
            return "RISK";
        }
        return "CRITICAL";
    }

    private static void awaitStartSignal(String signalFile) throws IOException, InterruptedException {
        if (signalFile == null || signalFile.isEmpty()) {
            return;
        }
        Path signal = Paths.get(signalFile);
        long deadline = System.nanoTime() + 120_000_000_000L;
        while (!Files.exists(signal)) {
            if (System.nanoTime() >= deadline) {
                throw new IOException("Timed out waiting for benchmark start signal: " + signal);
            }
            Thread.sleep(25);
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

    private static void resetMetricsFiles(Path metricsPath) throws IOException {
        if (metricsPath == null) {
            return;
        }
        Path absolutePath = metricsPath.toAbsolutePath();
        Path parent = absolutePath.getParent();
        if (parent != null) {
            Files.createDirectories(parent);
        }
        Files.deleteIfExists(absolutePath);
        Files.deleteIfExists(notificationSummaryPath(absolutePath));
    }

    private static Path notificationSummaryPath(Path metricsPath) {
        String fileName = metricsPath.getFileName().toString();
        String summaryName = fileName.endsWith(".csv")
                ? fileName.substring(0, fileName.length() - 4) + "-notifications.csv"
                : fileName + "-notifications.csv";
        return metricsPath.resolveSibling(summaryName);
    }

    private static void awaitNotificationDrain() throws InterruptedException {
        long drainMs = Long.getLong("client.notification.drain.ms", 3000L);
        if (drainMs < 0) {
            throw new IllegalArgumentException("client.notification.drain.ms cannot be negative");
        }
        if (drainMs > 0) {
            Thread.sleep(drainMs);
        }
    }

    private static void writeNotificationSummary(Path metricsPath, String busId,
                                                 BusNotificationSubscriber subscriber)
            throws IOException {
        if (metricsPath == null) {
            return;
        }
        Path summaryPath = notificationSummaryPath(metricsPath.toAbsolutePath());
        try (BufferedWriter summary = Files.newBufferedWriter(summaryPath)) {
            summary.write("bus_id,general_interest_received,critical_actions_received,"
                    + "risk_notifications_received");
            summary.newLine();
            summary.write(String.format(Locale.ROOT, "%s,%d,%d,%d", busId,
                    subscriber.generalInterestReceived(), subscriber.criticalActionsReceived(),
                    subscriber.riskAlertsReceived()));
            summary.newLine();
        }
    }

    private static void writeMetric(BufferedWriter writer, String busId, int sequence,
                                    String messageId, String tag, double latencyMs,
                                    double jitterMs, boolean archived, boolean notificationSuccess,
                                    int expected,
                                    int delivered, int queued, long successfulMessages,
                                    int attemptedMessages, long elapsedNanos)
            throws IOException {
        double elapsedSeconds = elapsedNanos / 1_000_000_000.0;
        double throughput = elapsedSeconds == 0 ? 0 : successfulMessages / elapsedSeconds;
        writer.write(String.format(Locale.ROOT,
            "%s,%d,%s,%s,%.6f,%.6f,%d,%d,%d,%d,%d,%.6f,%.6f",
                busId, sequence, messageId, tag, latencyMs, jitterMs,
            archived ? 1 : 0, expected, delivered, queued,
            notificationSuccess ? 1 : 0,
                throughput, (double) successfulMessages / attemptedMessages));
        writer.newLine();
    }
}
