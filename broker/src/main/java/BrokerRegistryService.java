import com.zeroc.Ice.Current;
import Demo.BusNotificationObserverPrx;
import Demo.BrokerRegistry;
import Demo.ClientRegistration;
import Demo.DisplayRegistration;
import Demo.AlertViewPrx;
import Demo.NotificationSubjectPrx;

import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

public class BrokerRegistryService implements BrokerRegistry {
    private final Map<String, NotificationSubjectPrx> servers = new ConcurrentHashMap<>();
    private final Map<String, BusNotificationObserverPrx> clients = new ConcurrentHashMap<>();
    private final Map<String, AlertViewPrx> displays = new ConcurrentHashMap<>();

    @Override
    public void registerServer(String serverId, NotificationSubjectPrx service, Current current) {
        requireId(serverId, "server");
        if (service == null) {
            throw new IllegalArgumentException("Server proxy cannot be null");
        }
        servers.put(serverId, service);
        System.out.println("Registered server: " + serverId);
    }

    @Override
    public void unregisterServer(String serverId, NotificationSubjectPrx service, Current current) {
        requireId(serverId, "server");
        servers.computeIfPresent(serverId, (ignored, registered) ->
                registered.equals(service) ? null : registered);
        System.out.println("Unregistered server: " + serverId);
    }

    @Override
    public NotificationSubjectPrx resolveServer(String serverId, Current current) {
        requireId(serverId, "server");
        return servers.get(serverId);
    }

    @Override
    public String[] listServers(Current current) {
        return servers.keySet().stream().sorted().toArray(String[]::new);
    }

    @Override
    public void registerClient(String busId, BusNotificationObserverPrx observer, Current current) {
        requireId(busId, "bus");
        if (observer == null) {
            throw new IllegalArgumentException("Observer proxy cannot be null");
        }
        clients.put(busId, observer);
        System.out.println("Registered client: " + busId);
    }

    @Override
    public void unregisterClient(String busId, BusNotificationObserverPrx observer, Current current) {
        requireId(busId, "bus");
        clients.computeIfPresent(busId, (ignored, registered) ->
                registered.equals(observer) ? null : registered);
        System.out.println("Unregistered client: " + busId);
    }

    @Override
    public ClientRegistration[] listClients(Current current) {
        return clients.entrySet().stream()
                .sorted(Map.Entry.comparingByKey())
                .map(entry -> new ClientRegistration(entry.getKey(), entry.getValue()))
                .toArray(ClientRegistration[]::new);
    }

    @Override
    public void registerDisplay(String displayId, AlertViewPrx view, Current current) {
        requireId(displayId, "display");
        if (view == null) {
            throw new IllegalArgumentException("Display proxy cannot be null");
        }
        displays.put(displayId, view);
        System.out.println("Registered OCC display: " + displayId);
    }

    @Override
    public void unregisterDisplay(String displayId, AlertViewPrx view, Current current) {
        requireId(displayId, "display");
        displays.computeIfPresent(displayId, (ignored, registered) ->
                registered.equals(view) ? null : registered);
        System.out.println("Unregistered OCC display: " + displayId);
    }

    @Override
    public DisplayRegistration[] listDisplays(Current current) {
        return displays.entrySet().stream()
                .sorted(Map.Entry.comparingByKey())
                .map(entry -> new DisplayRegistration(entry.getKey(), entry.getValue()))
                .toArray(DisplayRegistration[]::new);
    }

    private static void requireId(String id, String type) {
        if (id == null || !id.matches("[A-Za-z0-9._-]+") || ".".equals(id) || "..".equals(id)) {
            throw new IllegalArgumentException("Invalid " + type + " id: " + id);
        }
    }
}
