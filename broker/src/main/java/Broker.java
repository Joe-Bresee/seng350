import com.zeroc.Ice.ObjectAdapter;
import com.zeroc.Ice.Util;

public class Broker {
    public static void main(String[] args) {
        try (com.zeroc.Ice.Communicator communicator = Util.initialize(args, "broker.cfg")) {
            ObjectAdapter adapter = communicator.createObjectAdapter("Registry");
            adapter.add(new BrokerRegistryService(), Util.stringToIdentity("BrokerRegistry"));
            adapter.activate();
            System.out.println("Broker registry running");
            communicator.waitForShutdown();
        }
    }
}
