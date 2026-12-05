import java.awt.GraphicsEnvironment;
import java.lang.reflect.InvocationTargetException;
import java.util.Locale;
import javax.swing.JFrame;
import javax.swing.JScrollPane;
import javax.swing.JTextArea;
import javax.swing.SwingUtilities;

final class OCCAlertDisplay {
    private final JTextArea alertText = new JTextArea();
    private final boolean graphical = !GraphicsEnvironment.isHeadless();

    OCCAlertDisplay(String displayId) {
        if (!graphical && Boolean.getBoolean("display.require.graphical")) {
            throw new IllegalStateException(
                    "OCC display requires an active graphical desktop session");
        }
        if (graphical) {
            try {
                SwingUtilities.invokeAndWait(() -> {
                    JFrame frame = new JFrame("OCC Operator Alerts - " + displayId);
                    frame.setDefaultCloseOperation(JFrame.DISPOSE_ON_CLOSE);
                    alertText.setEditable(false);
                    frame.add(new JScrollPane(alertText));
                    frame.setSize(720, 420);
                    frame.setLocationByPlatform(true);
                    frame.setVisible(true);
                });
            } catch (InterruptedException exception) {
                Thread.currentThread().interrupt();
                throw new IllegalStateException("Interrupted while opening OCC display", exception);
            } catch (InvocationTargetException exception) {
                throw new IllegalStateException("Unable to open OCC display window",
                        exception.getCause());
            }
        }
    }

    void display(Demo.Alert alert) {
        String text = String.format(Locale.ROOT, "%s | %s | bus=%s | %s",
                alert.timestamp, alert.tag, alert.busId, alert.message);
        if (!graphical) {
            System.out.println("OCC operator alert: " + text);
            return;
        }
        SwingUtilities.invokeLater(() -> {
            alertText.append(text);
            alertText.append(System.lineSeparator());
            alertText.setCaretPosition(alertText.getDocument().getLength());
        });
    }
}
