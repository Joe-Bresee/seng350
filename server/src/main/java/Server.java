public class Server {
    public static void main(String[] args) {
        String configFile = "server.cfg";
        java.util.List<String> iceArguments = new java.util.ArrayList<>();
        for (String argument : args) {
            if (argument.startsWith("--config=")) {
                configFile = argument.substring("--config=".length());
            } else {
                iceArguments.add(argument);
            }
        }

        try (com.zeroc.Ice.Communicator communicator = com.zeroc.Ice.Util.initialize(
                iceArguments.toArray(new String[0]), configFile)) {
            com.zeroc.Ice.ObjectAdapter adapter = communicator.createObjectAdapter("Service");
            Demo.BrokerRegistryPrx registry = Demo.BrokerRegistryPrx.checkedCast(
                    communicator.propertyToProxy("BrokerRegistry.Proxy"));
            if (registry == null) {
                throw new IllegalStateException("BrokerRegistry.Proxy is not configured");
            }
            AlertModelStore alertModel = new AlertModelStore();
            OCCAlertView alertView = new OCCAlertView();
            ControlCenter controlCenter = new ControlCenter(registry, alertModel, alertView);
            Demo.NotificationSubjectPrx subject = Demo.NotificationSubjectPrx.uncheckedCast(
                    adapter.add(controlCenter,
                            com.zeroc.Ice.Util.stringToIdentity("NotificationSubject")));
            adapter.add(new AlertControllerEndpoint(controlCenter),
                    com.zeroc.Ice.Util.stringToIdentity("AlertController"));
            adapter.add(alertModel, com.zeroc.Ice.Util.stringToIdentity("AlertModel"));
            adapter.add(alertView, com.zeroc.Ice.Util.stringToIdentity("AlertView"));
            adapter.activate();
            registry.registerServer("central", subject);
            try {
                System.out.println("Control center registered with broker using configuration: " + configFile);
                communicator.waitForShutdown();
            } finally {
                registry.unregisterServer("central", subject);
            }
        }
    }
}