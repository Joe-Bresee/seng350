import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Locale;

public class ImageStorage {
    private static final DateTimeFormatter FILE_TIMESTAMP =
            DateTimeFormatter.ofPattern("yyyy-MM-dd-HH-mm-ss-SSS");
    private final Path rootDirectory;

    public ImageStorage(Path rootDirectory) {
        this.rootDirectory = rootDirectory;
    }

    public Path store(Demo.ImageMessage message) throws IOException {
        if (message.busId == null || !message.busId.matches("[A-Za-z0-9._-]+")
                || ".".equals(message.busId) || "..".equals(message.busId)) {
            throw new IllegalArgumentException("Invalid bus id: " + message.busId);
        }
        if (message.tag == null
                || !message.tag.matches("(?i)CRITICAL|RISK|GENERALINTEREST|NORMAL")) {
            throw new IllegalArgumentException("Invalid event tag: " + message.tag);
        }
        Path normalizedRoot = rootDirectory.toAbsolutePath().normalize();
        Path busDirectory = normalizedRoot.resolve(message.busId).normalize();
        if (!busDirectory.startsWith(normalizedRoot)) {
            throw new IllegalArgumentException("Bus id resolves outside the storage directory");
        }
        Files.createDirectories(busDirectory);
        String baseName = message.tag.trim().toUpperCase(Locale.ROOT) + "-"
                + FILE_TIMESTAMP.format(LocalDateTime.parse(message.timestamp));
        Path imagePath;
        int suffix = 1;
        while (true) {
            imagePath = busDirectory.resolve(baseName
                    + (suffix == 1 ? "" : "-" + (suffix - 1)) + ".jpg");
            try {
                Files.write(imagePath, message.image, StandardOpenOption.CREATE_NEW,
                        StandardOpenOption.WRITE);
                return imagePath;
            } catch (java.nio.file.FileAlreadyExistsException ignored) {
                suffix++;
            }
        }
    }
}