module Demo
{
    sequence<string> StringSeq;
    sequence<byte> ImageData;

    struct ImageMessage
    {
        string messageId;
        string busId;
        string tag;
        string timestamp;
        ImageData image;
    };

    struct Alert
    {
        string messageId;
        string busId;
        string tag;
        string message;
        string timestamp;
    };
    sequence<Alert> AlertSeq;

    struct NotificationReceipt
    {
        int expected;
        int delivered;
        int queued;
    };

    struct IngestReceipt
    {
        string messageId;
        bool archived;
        long storedAtEpochMillis;
        int notificationsExpected;
        int notificationsDelivered;
        int notificationsQueued;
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
        IngestReceipt sendMessage(ImageMessage message);
    }

    interface AlertModel
    {
        void recordAlert(Alert alert);
        AlertSeq getAlerts();
    }

    interface AlertView
    {
        void displayAlert(Alert alert);
    }

    struct DisplayRegistration
    {
        string displayId;
        AlertView* view;
    };
    sequence<DisplayRegistration> DisplayRegistrationSeq;

    interface AlertController
    {
        NotificationReceipt handleAlert(Alert alert);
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
        void registerDisplay(string displayId, AlertView* view);
        void unregisterDisplay(string displayId, AlertView* view);
        DisplayRegistrationSeq listDisplays();
    }
}
