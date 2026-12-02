import java.util.Locale;

public class CriticalityProcessor {
    public EventTag determineTag(String tag) {
        return EventTag.valueOf(tag.trim().toUpperCase(Locale.ROOT));
    }

    public enum EventTag {
        GENERALINTEREST,
        RISK,
        CRITICAL,
        NORMAL
    }
}