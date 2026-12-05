import com.zeroc.Ice.ObjectAdapter;
import com.zeroc.Ice.ObjectPrx;
import com.zeroc.Ice.Util;

public final class Display implements Demo.AlertView {
    private final OCCAlertDisplay view;

    private Display(String displayId) {
        view = new OCCAlertDisplay(displayId);
    }

    public static void main(String[] args) {
        if (args.length != 1 || !args[0].matches("[A-Za-z0-9._-]+")
                || ".".equals(args[0]) || "..".equals(args[0])) {
            throw new IllegalArgumentException("Usage: Display <displayId>");
        }

        String displayId = args[0];
        try (com.zeroc.Ice.Communicator communicator =
                     Util.initialize(new String[0], "display.cfg")) {
            Demo.BrokerRegistryPrx registry = Demo.BrokerRegistryPrx.checkedCast(
                    communicator.propertyToProxy("BrokerRegistry.Proxy"));
            if (registry == null) {
                throw new IllegalStateException("BrokerRegistry.Proxy is not configured");
            }

            ObjectAdapter adapter = communicator.createObjectAdapterWithEndpoints(
                    "OCCDisplay", callbackEndpoint());
            Display display = new Display(displayId);
            ObjectPrx proxy = adapter.add(
                    display, Util.stringToIdentity("OCCDisplay-" + displayId));
            adapter.activate();
            Demo.AlertViewPrx view = Demo.AlertViewPrx.uncheckedCast(proxy);

            registry.registerDisplay(displayId, view);
            try {
                System.out.println("OCC display ready: station=" + displayId);
                communicator.waitForShutdown();
            } finally {
                registry.unregisterDisplay(displayId, view);
            }
        }
    }

    @Override
    public void displayAlert(Demo.Alert alert, com.zeroc.Ice.Current current) {
        view.display(alert);
    }

    private static String callbackEndpoint() {
        String portValue = System.getProperty("display.callback.port");
        String host = System.getProperty("display.callback.host");
        if (portValue == null) {
            return "tcp -p 0";
        }
        int port;
        try {
            port = Integer.parseInt(portValue);
        } catch (NumberFormatException exception) {
            throw new IllegalArgumentException("display.callback.port must be a valid port", exception);
        }
        if (port < 1 || port > 65535) {
            throw new IllegalArgumentException("display.callback.port must be between 1 and 65535");
        }
        if (host == null || host.isBlank() || !host.matches("[A-Za-z0-9._-]+")) {
            throw new IllegalArgumentException(
                    "display.callback.host must be set to a reachable host when using a fixed port");
        }
        return "tcp -h " + host + " -p " + port;
    }
}
