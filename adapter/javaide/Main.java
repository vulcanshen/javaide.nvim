package javaide;

import java.io.BufferedInputStream;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;

/** Debug Adapter Protocol over stdin/stdout. */
public final class Main {
  private static final OutputStream OUT = new FileOutputStream(FileDescriptor.out);
  private static int seq = 1;

  public static void main(String[] argv) throws IOException {
    System.setOut(System.err); // stdout belongs to the protocol
    var debugger = new Debugger();
    // nvim-dap ends the adapter with a signal: take the program down too, and do not report a failure
    Runtime.getRuntime().addShutdownHook(new Thread(() -> {
      debugger.kill();
      Runtime.getRuntime().halt(0);
    }));
    InputStream in = new BufferedInputStream(System.in);
    for (String message = read(in); message != null; message = read(in)) {
      var request = asMap(Json.parse(message));
      if ("response".equals(request.get("type"))) { // we only ever ask for a terminal
        debugger.started(request);
        continue;
      }
      String command = (String) request.get("command");
      var response = new LinkedHashMap<String, Object>();
      response.put("type", "response");
      response.put("request_seq", request.get("seq"));
      response.put("command", command);
      try {
        response.put("body", debugger.handle(command, asMap(request.get("arguments"))));
        response.put("success", true);
      } catch (Exception e) {
        response.put("success", false);
        response.put("message", e.getMessage() == null ? e.toString() : e.getMessage());
      }
      send(response);
      if (command.equals("disconnect")) break;
    }
    System.exit(0);
  }

  @SuppressWarnings("unchecked")
  static Map<String, Object> asMap(Object value) {
    return value == null ? Map.of() : (Map<String, Object>) value;
  }

  static void event(String name, Map<String, Object> body) {
    var event = new LinkedHashMap<String, Object>();
    event.put("type", "event");
    event.put("event", name);
    event.put("body", body);
    send(event);
  }

  static void request(String command, Map<String, Object> arguments) {
    var request = new LinkedHashMap<String, Object>();
    request.put("type", "request");
    request.put("command", command);
    request.put("arguments", arguments);
    send(request);
  }

  private static synchronized void send(Map<String, Object> message) {
    message.put("seq", seq++);
    byte[] body = Json.write(message).getBytes(StandardCharsets.UTF_8);
    try {
      OUT.write(("Content-Length: " + body.length + "\r\n\r\n").getBytes(StandardCharsets.US_ASCII));
      OUT.write(body);
      OUT.flush();
    } catch (IOException e) {
      System.exit(1); // the editor is gone
    }
  }

  private static String read(InputStream in) throws IOException {
    int length = 0;
    while (true) {
      var line = new StringBuilder();
      int c;
      while ((c = in.read()) != '\n') {
        if (c < 0) return null;
        if (c != '\r') line.append((char) c);
      }
      if (line.isEmpty()) break;
      if (line.toString().startsWith("Content-Length:")) length = Integer.parseInt(line.substring(15).trim());
    }
    return new String(in.readNBytes(length), StandardCharsets.UTF_8);
  }
}
