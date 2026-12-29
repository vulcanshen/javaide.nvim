package javaide;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Just enough JSON for the Debug Adapter Protocol. */
final class Json {
  private final String s;
  private int i;

  private Json(String s) {
    this.s = s;
  }

  static Object parse(String text) {
    return new Json(text).value();
  }

  private char next() {
    while (Character.isWhitespace(s.charAt(i))) i++;
    return s.charAt(i);
  }

  private Object value() {
    switch (next()) {
      case '{' -> {
        var map = new LinkedHashMap<String, Object>();
        i++;
        while (next() != '}') {
          String key = string();
          next();
          i++; // colon
          map.put(key, value());
          if (next() == ',') i++;
        }
        i++;
        return map;
      }
      case '[' -> {
        var list = new ArrayList<Object>();
        i++;
        while (next() != ']') {
          list.add(value());
          if (next() == ',') i++;
        }
        i++;
        return list;
      }
      case '"' -> {
        return string();
      }
      default -> {
        int start = i;
        while (i < s.length() && "+-.".indexOf(s.charAt(i)) >= 0 || i < s.length() && Character.isLetterOrDigit(s.charAt(i))) i++;
        String word = s.substring(start, i);
        return switch (word) {
          case "true" -> true;
          case "false" -> false;
          case "null" -> null;
          default -> {
            double d = Double.parseDouble(word);
            if (d == Math.rint(d)) yield (long) d;
            yield d;
          }
        };
      }
    }
  }

  private String string() {
    var out = new StringBuilder();
    next();
    i++;
    while (s.charAt(i) != '"') {
      char c = s.charAt(i++);
      if (c != '\\') {
        out.append(c);
        continue;
      }
      c = s.charAt(i++);
      switch (c) {
        case 'n' -> out.append('\n');
        case 't' -> out.append('\t');
        case 'r' -> out.append('\r');
        case 'b' -> out.append('\b');
        case 'f' -> out.append('\f');
        case 'u' -> {
          out.append((char) Integer.parseInt(s.substring(i, i + 4), 16));
          i += 4;
        }
        default -> out.append(c);
      }
    }
    i++;
    return out.toString();
  }

  static String write(Object value) {
    var out = new StringBuilder();
    write(value, out);
    return out.toString();
  }

  private static void write(Object value, StringBuilder out) {
    switch (value) {
      case Map<?, ?> map -> {
        String sep = "{";
        if (map.isEmpty()) out.append(sep);
        for (var e : map.entrySet()) {
          out.append(sep);
          write(e.getKey().toString(), out);
          out.append(":");
          write(e.getValue(), out);
          sep = ",";
        }
        out.append("}");
      }
      case List<?> list -> {
        out.append("[");
        for (int n = 0; n < list.size(); n++) {
          if (n > 0) out.append(",");
          write(list.get(n), out);
        }
        out.append("]");
      }
      case String text -> {
        out.append('"');
        for (char c : text.toCharArray()) {
          if (c == '"' || c == '\\') out.append('\\').append(c);
          else if (c < 32) out.append(String.format("%cu%04x", 92, (int) c));
          else out.append(c);
        }
        out.append('"');
      }
      case null, default -> out.append(value);
    }
  }
}
