import com.zeroc.Ice.Current;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.LongAdder;

public class BusNotificationSubscriber implements Demo.BusNotificationObserver {
    private final CountDownLatch notificationReceived = new CountDownLatch(1);
    private final boolean logNotifications = !Boolean.getBoolean("benchmark.quiet");
    private final LongAdder generalInterestReceived = new LongAdder();
    private final LongAdder criticalActionsReceived = new LongAdder();
    private final LongAdder riskAlertsReceived = new LongAdder();

    @Override
    public void notifyCallback(String message, Current current) {
        if (message.startsWith("GENERALINTEREST from ")) {
            generalInterestReceived.increment();
        } else if (message.startsWith("ACTION for ")) {
            criticalActionsReceived.increment();
        } else if (message.startsWith("RISK for ")) {
            riskAlertsReceived.increment();
        }
        if (logNotifications) {
            System.out.println("Notification received: " + message);
        }
        notificationReceived.countDown();
    }

    public void awaitNotification(long timeoutMs) throws InterruptedException {
        notificationReceived.await(timeoutMs, TimeUnit.MILLISECONDS);
    }

    public long generalInterestReceived() {
        return generalInterestReceived.sum();
    }

    public long criticalActionsReceived() {
        return criticalActionsReceived.sum();
    }

    public long riskAlertsReceived() {
        return riskAlertsReceived.sum();
    }
}