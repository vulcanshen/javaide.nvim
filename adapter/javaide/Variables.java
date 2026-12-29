package javaide;

import com.sun.jdi.AbsentInformationException;
import com.sun.jdi.ArrayReference;
import com.sun.jdi.CharValue;
import com.sun.jdi.ClassType;
import com.sun.jdi.IncompatibleThreadStateException;
import com.sun.jdi.LocalVariable;
import com.sun.jdi.ObjectReference;
import com.sun.jdi.PrimitiveValue;
import com.sun.jdi.StringReference;
import com.sun.jdi.ThreadReference;
import com.sun.jdi.Value;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** What the user can look at while the program is suspended. References die when it resumes. */
final class Variables {
  private static final int MAX_ELEMENTS = 200;
  private static final int MAX_TEXT = 1000;
  private static final Set<String> BOXES = Set.of("java.lang.Integer", "java.lang.Long", "java.lang.Double",
      "java.lang.Float", "java.lang.Boolean", "java.lang.Character", "java.lang.Short", "java.lang.Byte");

  private record Frame(ThreadReference thread, int depth) {}

  private record Item(ThreadReference thread, ObjectReference object) {}

  private final Map<Long, Object> references = new HashMap<>();
  private long next = 1;

  void clear() {
    references.clear();
  }

  long frame(ThreadReference thread, int depth) {
    references.put(next, new Frame(thread, depth));
    return next++;
  }

  List<Object> children(long reference) throws Exception {
    var values = new LinkedHashMap<String, Value>();
    ThreadReference thread;
    switch (references.get(reference)) {
      case Frame frame -> {
        thread = frame.thread;
        values = locals(frame);
      }
      case Item item -> {
        thread = item.thread;
        values = parts(item);
      }
      case null, default -> throw new IllegalStateException("The program has moved on");
    }
    // Describing a collection runs code in the program, which invalidates its frames: read first.
    var result = new ArrayList<Object>();
    values.forEach((name, value) -> result.add(describe("name", name, "value", value, thread)));
    return result;
  }

  Map<String, Object> evaluate(String expression, Long frameId) throws Exception {
    if (!(references.get(frameId) instanceof Frame frame)) throw new IllegalStateException("The program is not suspended");
    if (!expression.strip().matches("[\\w$]+(\\.[\\w$]+)*")) {
      throw new UnsupportedOperationException("Only variables and fields (a.b.c) can be evaluated for now");
    }
    Value value = null;
    String done = null;
    for (String name : expression.strip().split("\\.")) {
      if (done == null) {
        var locals = locals(frame);
        if (locals.containsKey(name)) value = locals.get(name);
        else value = field(locals.get("this"), name);
      } else {
        value = field(value, name);
      }
      done = name;
    }
    return describe("expression", expression, "result", value, frame.thread);
  }

  private static Value field(Value owner, String name) {
    if (owner instanceof ArrayReference array && name.equals("length")) return array.virtualMachine().mirrorOf(array.length());
    var field = owner instanceof ObjectReference object ? object.referenceType().fieldByName(name) : null;
    if (field == null) throw new IllegalArgumentException("Cannot find " + name);
    return ((ObjectReference) owner).getValue(field);
  }

  private static LinkedHashMap<String, Value> locals(Frame at) throws IncompatibleThreadStateException {
    var frame = at.thread.frame(at.depth);
    var result = new LinkedHashMap<String, Value>();
    if (frame.thisObject() != null) result.put("this", frame.thisObject());
    try {
      for (LocalVariable local : frame.visibleVariables()) result.put(local.name(), frame.getValue(local));
    } catch (AbsentInformationException e) {
      // compiled without variable names
    }
    return result;
  }

  private LinkedHashMap<String, Value> parts(Item item) {
    var result = new LinkedHashMap<String, Value>();
    var object = item.object;
    if (isA(object, "java.util.Map") && call(item, "entrySet", "()Ljava/util/Set;") instanceof ObjectReference entries
        && call(new Item(item.thread, entries), "toArray", "()[Ljava/lang/Object;") instanceof ArrayReference array) {
      for (Value entry : first(array)) {
        var pair = new Item(item.thread, (ObjectReference) entry);
        Value key = call(pair, "getKey", "()Ljava/lang/Object;");
        result.put(text(key, item.thread), call(pair, "getValue", "()Ljava/lang/Object;"));
      }
      return result;
    }
    if (isA(object, "java.util.Collection") && call(item, "toArray", "()[Ljava/lang/Object;") instanceof ArrayReference array) {
      object = array;
    }
    if (object instanceof ArrayReference array) {
      for (Value value : first(array)) result.put("[" + result.size() + "]", value);
      return result;
    }
    for (var field : object.referenceType().allFields()) {
      if (!field.isStatic() && !field.isSynthetic()) result.put(field.name(), object.getValue(field));
    }
    return result;
  }

  private static List<Value> first(ArrayReference array) {
    return array.length() == 0 ? List.of() : array.getValues(0, Math.min(array.length(), MAX_ELEMENTS));
  }

  private Map<String, Object> describe(String nameKey, String name, String valueKey, Value value, ThreadReference thread) {
    long reference = 0;
    if (value instanceof ObjectReference object && !isPlain(object)) {
      reference = next++;
      references.put(reference, new Item(thread, object));
    }
    return Map.of(nameKey, name, valueKey, text(value, thread), "variablesReference", reference,
        "type", value == null ? "null" : value.type().name());
  }

  private static boolean isPlain(ObjectReference object) {
    return object instanceof StringReference || BOXES.contains(object.referenceType().name()) || isEnum(object);
  }

  private static boolean isEnum(ObjectReference object) {
    return object.referenceType() instanceof ClassType type && type.isEnum();
  }

  private String text(Value value, ThreadReference thread) {
    return switch (value) {
      case null -> "null";
      case StringReference s -> {
        String text = s.value();
        yield '"' + (text.length() > MAX_TEXT ? text.substring(0, MAX_TEXT) + "…" : text) + '"';
      }
      case CharValue c -> "'" + c.value() + "'";
      case PrimitiveValue p -> p.toString();
      case ArrayReference array -> {
        String type = simple(array.referenceType().name());
        yield type.replaceFirst("\\[]", "[" + array.length() + "]");
      }
      case ObjectReference object -> {
        var type = object.referenceType();
        if (BOXES.contains(type.name())) yield text(object.getValue(type.fieldByName("value")), thread);
        if (isEnum(object)) yield ((StringReference) object.getValue(type.fieldByName("name"))).value();
        if (isA(object, "java.util.Collection") || isA(object, "java.util.Map")) {
          Value size = call(new Item(thread, object), "size", "()I");
          if (size != null) yield simple(type.name()) + " (size " + size + ")";
        }
        yield simple(type.name()) + "@" + object.uniqueID();
      }
      default -> value.toString();
    };
  }

  private static String simple(String type) {
    return type.substring(type.lastIndexOf('.') + 1);
  }

  /** Only the JDK's own collections: calling into user code while looking at a variable could change the program. */
  private static boolean isA(ObjectReference object, String collection) {
    return object.referenceType() instanceof ClassType type && type.name().startsWith("java.util.")
        && type.allInterfaces().stream().anyMatch(i -> i.name().equals(collection));
  }

  private static Value call(Item item, String name, String signature) {
    try {
      var method = ((ClassType) item.object.referenceType()).concreteMethodByName(name, signature);
      return item.object.invokeMethod(item.thread, method, List.of(), ObjectReference.INVOKE_SINGLE_THREADED);
    } catch (Exception e) {
      return null; // a paused thread cannot run code: the caller shows plain fields instead
    }
  }
}
