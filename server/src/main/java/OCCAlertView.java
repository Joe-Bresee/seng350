import com.zeroc.Ice.Current;

import java.awt.GraphicsEnvironment;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import javax.swing.JFrame;
import javax.swing.JScrollPane;
import javax.swing.JTextArea;
import javax.swing.SwingUtilities;

public final class OCCAlertView implements Demo.AlertView {
    private final JTextArea alertText = new JTextArea();
    private final boolean graphical = !GraphicsEnvironment.isHeadless();

    public OCCAlertView() {
        if (graphical) {
            SwingUtilities.invokeLater(() -> {
                JFrame frame = new JFrame("OCC Safety Alerts");
                frame.setDefaultCloseOperation(JFrame.DISPOSE_ON_CLOSE);
                alertText.setEditable(false);
                frame.add(new JScrollPane(alertText));
                frame.setSize(720, 420);
                frame.setLocationByPlatform(true);
                frame.setVisible(true);
            });
        }
    }

    @Override
    public void displayAlert(Demo.Alert alert, Current current) {
        String text = String.format(Locale.ROOT, "%s | %s | bus=%s | %s",
                alert.timestamp, alert.tag, alert.busId, alert.message);
        if (!graphical) {
            System.out.println("OCC alert: " + text);
            return;
        }

        CountDownLatch displayed = new CountDownLatch(1);
        SwingUtilities.invokeLater(() -> {
            alertText.append(text);
            alertText.append(System.lineSeparator());
            alertText.setCaretPosition(alertText.getDocument().getLength());
            displayed.countDown();
        });
        try {
            displayed.await();
        } catch (InterruptedException exception) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("Interrupted while updating OCC alert view", exception);
        }
    }
}
