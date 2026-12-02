import com.zeroc.Ice.Current;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;

public final class AlertModelStore implements Demo.AlertModel {
    private static final int MAX_RETAINED_ALERTS = 10_000;
    private final Deque<Demo.Alert> alerts = new ArrayDeque<>();

    @Override
    public synchronized void recordAlert(Demo.Alert alert, Current current) {
        record(alert);
    }

    @Override
    public synchronized Demo.Alert[] getAlerts(Current current) {
        return alerts.toArray(new Demo.Alert[0]);
    }

    public synchronized void record(Demo.Alert alert) {
        alerts.addLast(alert);
        while (alerts.size() > MAX_RETAINED_ALERTS) {
            alerts.removeFirst();
        }
    }

    public synchronized List<Demo.Alert> snapshot() {
        return new ArrayList<>(alerts);
    }
}
