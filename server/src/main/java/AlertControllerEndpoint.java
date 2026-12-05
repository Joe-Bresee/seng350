import com.zeroc.Ice.Current;

public final class AlertControllerEndpoint implements Demo.AlertController {
    private final ControlCenter controlCenter;

    public AlertControllerEndpoint(ControlCenter controlCenter) {
        this.controlCenter = controlCenter;
    }

    @Override
    public Demo.NotificationReceipt handleAlert(Demo.Alert alert, Current current) {
        return controlCenter.handleAlert(alert, current);
    }
}
