module Demo
{
    sequence<string> StringSeq;
    sequence<byte> ImageData;

    struct ImageMessage
    {
        string busId;
        string tag;
        string timestamp;
        ImageData image;
    };

    interface BusNotificationObserver
    {
        void notifyCallback(string message);
    }

    struct ClientRegistration
    {
        string busId;
        BusNotificationObserver* observer;
    };
    sequence<ClientRegistration> ClientRegistrationSeq;

    interface NotificationSubject
    {
        void subscribe(BusNotificationObserver* callback, string busId);
        void unsubscribe(string busId, BusNotificationObserver* callback);
        StringSeq getState();
        void sendMessage(ImageMessage message);
    }

    interface BrokerRegistry
    {
        void registerServer(string serverId, NotificationSubject* service);
        void unregisterServer(string serverId, NotificationSubject* service);
        NotificationSubject* resolveServer(string serverId);
        StringSeq listServers();
        void registerClient(string busId, BusNotificationObserver* observer);
        void unregisterClient(string busId, BusNotificationObserver* observer);
        ClientRegistrationSeq listClients();
    }
}
