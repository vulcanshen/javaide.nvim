package javaide;

import com.sun.jdi.AbsentInformationException;
import com.sun.jdi.ArrayReference;
import com.sun.jdi.ArrayType;
import com.sun.jdi.BooleanValue;
import com.sun.jdi.ByteValue;
import com.sun.jdi.CharValue;
import com.sun.jdi.ClassNotLoadedException;
import com.sun.jdi.ClassObjectReference;
import com.sun.jdi.ClassType;
import com.sun.jdi.DoubleValue;
import com.sun.jdi.FloatValue;
import com.sun.jdi.IncompatibleThreadStateException;
import com.sun.jdi.IntegerValue;
import com.sun.jdi.InterfaceType;
import com.sun.jdi.InvocationException;
import com.sun.jdi.LongValue;
import com.sun.jdi.Method;
import com.sun.jdi.ObjectReference;
import com.sun.jdi.PrimitiveValue;
import com.sun.jdi.ReferenceType;
import com.sun.jdi.ShortValue;
import com.sun.jdi.StringReference;
import com.sun.jdi.ThreadReference;
import com.sun.jdi.Value;
import com.sun.jdi.VirtualMachine;
import com.sun.jdi.request.EventRequest;
import com.sun.jdi.request.StepRequest;
import com.sun.source.tree.ArrayAccessTree;
import com.sun.source.tree.BinaryTree;
import com.sun.source.tree.ClassTree;
import com.sun.source.tree.ConditionalExpressionTree;
import com.sun.source.tree.ExpressionTree;
import com.sun.source.tree.IdentifierTree;
import com.sun.source.tree.InstanceOfTree;
import com.sun.source.tree.LiteralTree;
import com.sun.source.tree.MemberSelectTree;
import com.sun.source.tree.MethodInvocationTree;
import com.sun.source.tree.NewClassTree;
import com.sun.source.tree.ParenthesizedTree;
import com.sun.source.tree.PrimitiveTypeTree;
import com.sun.source.tree.Tree;
import com.sun.source.tree.TypeCastTree;
import com.sun.source.tree.UnaryTree;
import com.sun.source.tree.VariableTree;
import com.sun.source.util.JavacTask;
import java.net.URI;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import javax.tools.Diagnostic;
import javax.tools.DiagnosticCollector;
import javax.tools.JavaFileObject;
import javax.tools.SimpleJavaFileObject;
import javax.tools.ToolProvider;

/**
 * Computes Java expressions in a frame of the suspended program. javac parses them; there is no type
 * checking, methods are chosen by the values at hand.
 */
final class Evaluator implements AutoCloseable {
  /** Boxes by primitive type. */
  static final Map<String, String> BOXES = Map.of("int", "java.lang.Integer", "long", "java.lang.Long",
      "double", "java.lang.Double", "float", "java.lang.Float", "boolean", "java.lang.Boolean",
      "char", "java.lang.Character", "short", "java.lang.Short", "byte", "java.lang.Byte");
  private static final List<String> WIDENING = List.of("byte", "short", "int", "long", "float", "double");
  private static final Object MISSING = new Object(); // null is a value

  // Costs of passing an argument: the method that is cheapest to call is the one Java would choose
  private static final int OBJECT = 100;
  private static final int BOXING = 1_000;
  private static final int VARARGS = 100_000;
  private static final int IMPOSSIBLE = 10_000_000;

  @SuppressWarnings("serial")
  private static final class NotFound extends IllegalArgumentException {
    NotFound(String name) {
      super("Cannot find " + name);
    }
  }

  private final ThreadReference thread;
  private final int depth;
  private final VirtualMachine vm;
  private final List<ObjectReference> kept = new ArrayList<>();

  Evaluator(ThreadReference thread, int depth) {
    this.thread = thread;
    this.depth = depth;
    this.vm = thread.virtualMachine();
  }

  @Override
  public void close() {
    kept.forEach(ObjectReference::enableCollection);
  }

  // Syntax --------------------------------------------------------------------

  static ExpressionTree parse(String expression) throws Exception {
    var source = new SimpleJavaFileObject(URI.create("string:///X.java"), JavaFileObject.Kind.SOURCE) {
      @Override
      public CharSequence getCharContent(boolean ignoreEncodingErrors) {
        return "class X { Object x = (" + expression + "\n); }";
      }
    };
    var problems = new DiagnosticCollector<JavaFileObject>();
    var task = (JavacTask) ToolProvider.getSystemJavaCompiler()
        .getTask(null, null, problems, List.of("-proc:none"), null, List.of(source));
    var unit = task.parse().iterator().next();
    for (var problem : problems.getDiagnostics()) {
      if (problem.getKind() == Diagnostic.Kind.ERROR) {
        throw new IllegalArgumentException("Not a Java expression: " + problem.getMessage(null));
      }
    }
    return ((VariableTree) ((ClassTree) unit.getTypeDecls().getFirst()).getMembers().getFirst()).getInitializer();
  }

  Value evaluate(Tree tree) throws Exception {
    return switch (tree) {
      case ParenthesizedTree t -> evaluate(t.getExpression());
      case LiteralTree t -> mirror(t.getValue());
      case IdentifierTree t -> value(t);
      case MemberSelectTree t -> value(t);
      case MethodInvocationTree t -> call(t);
      case NewClassTree t when t.getClassBody() == null -> create(t);
      case ArrayAccessTree t -> element(t);
      case UnaryTree t -> unary(t);
      case BinaryTree t -> binary(t);
      case ConditionalExpressionTree t -> evaluate(isTrue(t.getCondition()) ? t.getTrueExpression() : t.getFalseExpression());
      case InstanceOfTree t when t.getPattern() == null -> {
        var object = evaluate(t.getExpression());
        var type = find(t.getType().toString());
        yield vm.mirrorOf(object instanceof ObjectReference o && distance(o.referenceType(), type.name()) < IMPOSSIBLE);
      }
      case TypeCastTree t when t.getType() instanceof PrimitiveTypeTree type -> cast(evaluate(t.getExpression()), type);
      case TypeCastTree t -> evaluate(t.getExpression());
      default -> throw new UnsupportedOperationException("This cannot be evaluated: " + tree);
    };
  }

  boolean isTrue(Tree condition) throws Exception {
    if (java(evaluate(condition)) instanceof Boolean result) return result;
    throw new IllegalArgumentException("Not true or false: " + condition);
  }

  // Names ---------------------------------------------------------------------

  private Value value(ExpressionTree tree) throws Exception {
    Object found = lookUp(tree);
    if (found instanceof ReferenceType type) throw new IllegalArgumentException(type.name() + " is a class");
    return (Value) found;
  }

  /** The Value or the ReferenceType that a name, or an expression before a dot, stands for. */
  private Object lookUp(ExpressionTree tree) throws Exception {
    if (tree instanceof IdentifierTree identifier) {
      String name = identifier.getName().toString();
      Object variable = variable(name);
      return variable != MISSING ? variable : find(name);
    }
    if (!(tree instanceof MemberSelectTree select)) return evaluate(tree);
    String name = select.getIdentifier().toString();
    Object owner;
    try {
      owner = lookUp(select.getExpression());
    } catch (NotFound e) {
      var type = type(tree.toString()); // the names before the dot are a package
      if (type == null) throw e;
      return type;
    }
    if (owner instanceof ReferenceType type) {
      if (name.equals("class")) return type.classObject();
      var field = type.fieldByName(name);
      return field != null && field.isStatic() ? type.getValue(field) : find(type.name() + "$" + name);
    }
    if (owner instanceof ArrayReference array && name.equals("length")) return vm.mirrorOf(array.length());
    if (!(owner instanceof ObjectReference object)) throw new IllegalArgumentException(select.getExpression() + " is " + owner);
    var field = object.referenceType().fieldByName(name);
    if (field == null) throw new NotFound(name);
    return object.getValue(field);
  }

  private Object variable(String name) throws Exception {
    var frame = thread.frame(depth);
    if (name.equals("this") && frame.thisObject() != null) return frame.thisObject();
    try {
      var local = frame.visibleVariableByName(name);
      if (local != null) return frame.getValue(local);
    } catch (AbsentInformationException e) {
      // compiled without variable names
    }
    for (var object : instances()) {
      for (String candidate : List.of(name, "val$" + name)) { // val$: captured by an anonymous class
        var field = object.referenceType().fieldByName(candidate);
        if (field != null) return object.getValue(field);
      }
    }
    for (var type : enclosingTypes()) {
      var field = type.fieldByName(name);
      if (field != null && field.isStatic()) return type.getValue(field);
    }
    return MISSING;
  }

  /** this, and the objects around it when it is of an inner class. */
  private List<ObjectReference> instances() throws Exception {
    var result = new ArrayList<ObjectReference>();
    var object = thread.frame(depth).thisObject();
    while (object != null) {
      result.add(object);
      var outer = object.referenceType().fields().stream().filter(f -> f.name().startsWith("this$")).findFirst();
      object = outer.isPresent() ? (ObjectReference) object.getValue(outer.get()) : null;
    }
    return result;
  }

  private List<ReferenceType> enclosingTypes() throws Exception {
    var result = new ArrayList<ReferenceType>();
    var type = thread.frame(depth).location().declaringType();
    result.add(type);
    for (String name = type.name(); name.lastIndexOf('$') > 0;) {
      name = name.substring(0, name.lastIndexOf('$'));
      result.addAll(vm.classesByName(name));
    }
    return result;
  }

  private ReferenceType find(String name) throws Exception {
    var type = type(name);
    if (type == null) throw new NotFound(name);
    return type;
  }

  /** Imports are not in the compiled code, so a simple name can be of any class that is loaded. */
  private ReferenceType type(String name) throws Exception {
    var here = thread.frame(depth).location().declaringType();
    var names = new LinkedHashSet<String>();
    for (var type : enclosingTypes()) names.add(type.name() + "$" + name);
    names.add(here.name().substring(0, here.name().lastIndexOf('.') + 1) + name);
    names.addAll(List.of(name, "java.lang." + name, "java.util." + name));
    for (String candidate : names) {
      for (var type : vm.classesByName(candidate)) if (type.isPrepared()) return type;
    }
    var others = vm.allClasses().stream().filter(ReferenceType::isPrepared)
        .filter(t -> t.name().endsWith("." + name) || t.name().endsWith("$" + name)).toList();
    var different = Set.copyOf(others.stream().map(ReferenceType::name).toList());
    if (different.size() == 1) return others.getFirst();
    if (different.size() > 1) {
      throw new IllegalArgumentException(name + " can be " + String.join(" or ", different.stream().sorted().limit(5).toList()));
    }
    var classes = vm.classesByName("java.lang.Class").getFirst();
    for (String candidate : names) {
      try {
        var arguments = new ArrayList<Value>(List.of(mirror(candidate), vm.mirrorOf(true)));
        arguments.add(here.classLoader());
        return ((ClassObjectReference) invoke(classes, "forName", arguments)).reflectedType();
      } catch (IllegalStateException e) {
        // no such class
      }
    }
    return null;
  }

  // Calls ---------------------------------------------------------------------

  private Value call(MethodInvocationTree tree) throws Exception {
    if (tree.getMethodSelect() instanceof MemberSelectTree select) {
      Object owner = lookUp(select.getExpression());
      if (owner == null) throw new IllegalArgumentException(select.getExpression() + " is null");
      return invoke(owner, select.getIdentifier().toString(), arguments(tree.getArguments()));
    }
    String name = tree.getMethodSelect().toString();
    var owners = new ArrayList<Object>(instances());
    owners.addAll(enclosingTypes());
    for (Object owner : owners) {
      var type = owner instanceof ObjectReference object ? object.referenceType() : (ReferenceType) owner;
      if (!type.methodsByName(name).isEmpty()) return invoke(owner, name, arguments(tree.getArguments()));
    }
    throw new NotFound(name);
  }

  private Value create(NewClassTree tree) throws Exception {
    if (!(find(tree.getIdentifier().toString().replaceFirst("<.*", "")) instanceof ClassType type)) {
      throw new IllegalArgumentException("Not a class: " + tree.getIdentifier());
    }
    return invoke(type, "<init>", arguments(tree.getArguments()));
  }

  private List<Value> arguments(List<? extends ExpressionTree> trees) throws Exception {
    var result = new ArrayList<Value>();
    for (var tree : trees) result.add(evaluate(tree));
    return result;
  }

  private Value invoke(Object owner, String name, List<Value> arguments) throws Exception {
    var type = switch (owner) {
      case ReferenceType t -> t;
      case ObjectReference o -> o.referenceType();
      default -> throw new IllegalArgumentException(owner + " has no methods");
    };
    // An array has the methods of Object
    var methods = (type instanceof ArrayType ? vm.classesByName("java.lang.Object").getFirst() : type).methodsByName(name);
    Method best = null;
    int lowest = IMPOSSIBLE;
    for (var method : methods) {
      if (method.isBridge() || owner instanceof ReferenceType && !method.isStatic() && !method.isConstructor()) continue;
      int cost = cost(method, arguments);
      if (cost < lowest) {
        best = method;
        lowest = cost;
      }
    }
    if (best == null) {
      throw new IllegalArgumentException("No method " + name + " for these arguments in " + type.name());
    }
    var types = best.argumentTypeNames();
    var converted = new ArrayList<Value>();
    for (int i = 0; i < arguments.size(); i++) {
      converted.add(convert(arguments.get(i), lowest >= VARARGS ? varargsType(types, i) : types.get(i)));
    }
    return invoke(owner, best, converted);
  }

  /**
   * Runs a method in the program. A breakpoint or a class being loaded would suspend the thread, and the
   * call would never return: such requests are off meanwhile.
   */
  private Value invoke(Object owner, Method method, List<Value> arguments) throws Exception {
    int options = ObjectReference.INVOKE_SINGLE_THREADED;
    var manager = vm.eventRequestManager();
    var requests = new ArrayList<EventRequest>(manager.breakpointRequests());
    requests.addAll(manager.classPrepareRequests().stream().filter(r -> r.suspendPolicy() != EventRequest.SUSPEND_NONE).toList());
    requests.addAll(manager.stepRequests().stream().filter(r -> r.depth() == StepRequest.STEP_INTO).toList());
    requests.removeIf(request -> !request.isEnabled());
    requests.forEach(EventRequest::disable);
    try {
      return keep(switch (owner) {
        case ClassType type when method.isConstructor() -> type.newInstance(thread, method, arguments, options);
        case ObjectReference object when !method.isStatic() -> object.invokeMethod(thread, method, arguments, options);
        default -> method.declaringType() instanceof ClassType type
            ? type.invokeMethod(thread, method, arguments, options)
            : ((InterfaceType) method.declaringType()).invokeMethod(thread, method, arguments, options);
      });
    } catch (InvocationException e) {
      var exception = e.exception();
      var message = exception.getValue(exception.referenceType().fieldByName("detailMessage"));
      throw new IllegalStateException(exception.referenceType().name()
          + (message instanceof StringReference text ? ": " + text.value() : ""));
    } catch (IncompatibleThreadStateException e) {
      throw new UnsupportedOperationException("Methods can only be called when stopped at a breakpoint or after a step");
    } finally {
      requests.forEach(EventRequest::enable);
    }
  }

  private static int cost(Method method, List<Value> arguments) {
    var types = method.argumentTypeNames();
    int result = IMPOSSIBLE;
    if (types.size() == arguments.size()) {
      result = 0;
      for (int i = 0; i < types.size(); i++) result = Math.min(IMPOSSIBLE, result + cost(arguments.get(i), types.get(i)));
    }
    if (result == IMPOSSIBLE && method.isVarArgs() && arguments.size() >= types.size() - 1) {
      result = VARARGS;
      for (int i = 0; i < arguments.size(); i++) {
        result = Math.min(IMPOSSIBLE, result + cost(arguments.get(i), varargsType(types, i)));
      }
    }
    return result;
  }

  private static String varargsType(List<String> types, int argument) {
    return argument < types.size() - 1 ? types.get(argument) : types.getLast().replaceFirst("\\[]$", "");
  }

  private static int cost(Value value, String type) {
    if (value == null) return BOXES.containsKey(type) ? IMPOSSIBLE : 0;
    if (value instanceof PrimitiveValue) {
      String from = value.type().name();
      if (from.equals(type)) return 0;
      if (BOXES.containsKey(type)) {
        int steps = WIDENING.indexOf(type) - (from.equals("char") ? 1 : WIDENING.indexOf(from));
        return !WIDENING.contains(type) || from.equals("boolean") || steps <= 0 ? IMPOSSIBLE : steps;
      }
      if (BOXES.get(from).equals(type)) return BOXING;
      boolean fits = List.of("java.lang.Object", "java.io.Serializable", "java.lang.Comparable").contains(type)
          || type.equals("java.lang.Number") && WIDENING.contains(from);
      return fits ? BOXING + OBJECT : IMPOSSIBLE;
    }
    var from = ((ObjectReference) value).referenceType();
    if (!BOXES.containsKey(type)) return distance(from, type);
    return BOXES.containsValue(from.name()) ? Math.min(IMPOSSIBLE, BOXING + cost(unbox(value), type)) : IMPOSSIBLE;
  }

  /** How many steps up a type is from another. */
  private static int distance(ReferenceType from, String to) {
    if (from.name().equals(to)) return 0;
    if (to.equals("java.lang.Object")) return OBJECT;
    var parents = new ArrayList<ReferenceType>();
    switch (from) {
      case ClassType type -> {
        if (type.superclass() != null) parents.add(type.superclass());
        parents.addAll(type.interfaces());
      }
      case InterfaceType type -> parents.addAll(type.superinterfaces());
      case ArrayType type when to.endsWith("[]") -> {
        try {
          return type.componentType() instanceof ReferenceType component
              ? distance(component, to.substring(0, to.length() - 2)) : IMPOSSIBLE;
        } catch (ClassNotLoadedException e) {
          return IMPOSSIBLE;
        }
      }
      default -> {}
    }
    return parents.stream().mapToInt(parent -> Math.min(IMPOSSIBLE, distance(parent, to) + 1)).min().orElse(IMPOSSIBLE);
  }

  private Value convert(Value value, String type) throws Exception {
    if (value instanceof PrimitiveValue && !BOXES.containsKey(type)) {
      return invoke(find(BOXES.get(value.type().name())), "valueOf", List.of(value));
    }
    return BOXES.containsKey(type) ? unbox(value) : value;
  }

  // Operators -----------------------------------------------------------------

  private Value element(ArrayAccessTree tree) throws Exception {
    if (!(evaluate(tree.getExpression()) instanceof ArrayReference array)) {
      throw new IllegalArgumentException("Not an array: " + tree.getExpression());
    }
    if (!(java(evaluate(tree.getIndex())) instanceof Number index)) throw new IllegalArgumentException("Not a number: " + tree.getIndex());
    if (index.intValue() < 0 || index.intValue() >= array.length()) {
      throw new IllegalArgumentException("Index " + index + " is out of bounds, the length is " + array.length());
    }
    return array.getValue(index.intValue());
  }

  private Value unary(UnaryTree tree) throws Exception {
    if (tree.getKind() == Tree.Kind.LOGICAL_COMPLEMENT) return vm.mirrorOf(!isTrue(tree.getExpression()));
    Object value = java(evaluate(tree.getExpression()));
    return mirror(switch (tree.getKind()) {
      case UNARY_MINUS -> compute(Tree.Kind.MINUS, 0, value, tree);
      case UNARY_PLUS -> compute(Tree.Kind.PLUS, 0, value, tree);
      case BITWISE_COMPLEMENT -> compute(Tree.Kind.XOR, -1, value, tree);
      default -> throw new UnsupportedOperationException("This cannot be evaluated: " + tree);
    });
  }

  private Value binary(BinaryTree tree) throws Exception {
    switch (tree.getKind()) {
      case CONDITIONAL_AND -> {
        return vm.mirrorOf(isTrue(tree.getLeftOperand()) && isTrue(tree.getRightOperand()));
      }
      case CONDITIONAL_OR -> {
        return vm.mirrorOf(isTrue(tree.getLeftOperand()) || isTrue(tree.getRightOperand()));
      }
      default -> {}
    }
    Value left = evaluate(tree.getLeftOperand());
    Value right = evaluate(tree.getRightOperand());
    boolean equality = tree.getKind() == Tree.Kind.EQUAL_TO || tree.getKind() == Tree.Kind.NOT_EQUAL_TO;
    if (equality && !(left instanceof PrimitiveValue) && !(right instanceof PrimitiveValue)) {
      boolean same = left == null ? right == null : left.equals(right);
      return vm.mirrorOf(same == (tree.getKind() == Tree.Kind.EQUAL_TO));
    }
    if (tree.getKind() == Tree.Kind.PLUS && (left instanceof StringReference || right instanceof StringReference)) {
      return mirror(text(left) + text(right));
    }
    return mirror(compute(tree.getKind(), java(left), java(right), tree));
  }

  private String text(Value value) throws Exception {
    Object simple = java(value);
    if (simple != value || value == null) return String.valueOf(simple);
    return invoke(value, "toString", List.of()) instanceof StringReference text ? text.value() : "null";
  }

  private static Object compute(Tree.Kind operator, Object left, Object right, Tree tree) {
    if (left instanceof Boolean a && right instanceof Boolean b) {
      return switch (operator) {
        case EQUAL_TO -> a == b.booleanValue();
        case NOT_EQUAL_TO, XOR -> a != b.booleanValue();
        case AND -> a & b;
        case OR -> a | b;
        default -> throw new IllegalArgumentException("Wrong types: " + tree);
      };
    }
    if (left instanceof Character c) left = (int) c;
    if (right instanceof Character c) right = (int) c;
    if (!(left instanceof Number a && right instanceof Number b)) throw new IllegalArgumentException("Wrong types: " + tree);

    switch (operator) {
      case LEFT_SHIFT, RIGHT_SHIFT, UNSIGNED_RIGHT_SHIFT -> { // the type of the result is that of the left side
        int by = b.intValue();
        boolean isLong = a instanceof Long;
        return switch (operator) {
          case LEFT_SHIFT -> isLong ? (Object) (a.longValue() << by) : (Object) (a.intValue() << by);
          case RIGHT_SHIFT -> isLong ? (Object) (a.longValue() >> by) : (Object) (a.intValue() >> by);
          default -> isLong ? (Object) (a.longValue() >>> by) : (Object) (a.intValue() >>> by);
        };
      }
      default -> {}
    }
    boolean isDouble = a instanceof Double || b instanceof Double;
    if (isDouble || a instanceof Float || b instanceof Float) {
      double x = a.doubleValue();
      double y = b.doubleValue();
      Object result = switch (operator) {
        case PLUS -> x + y;
        case MINUS -> x - y;
        case MULTIPLY -> x * y;
        case DIVIDE -> x / y;
        case REMAINDER -> x % y;
        case EQUAL_TO -> x == y;
        case NOT_EQUAL_TO -> x != y;
        case LESS_THAN -> x < y;
        case LESS_THAN_EQUAL -> x <= y;
        case GREATER_THAN -> x > y;
        case GREATER_THAN_EQUAL -> x >= y;
        default -> throw new IllegalArgumentException("Wrong types: " + tree);
      };
      return result instanceof Double d && !isDouble ? (Object) d.floatValue() : result;
    }
    long x = a.longValue();
    long y = b.longValue();
    Object result = switch (operator) {
      case PLUS -> x + y;
      case MINUS -> x - y;
      case MULTIPLY -> x * y;
      case DIVIDE -> x / y;
      case REMAINDER -> x % y;
      case AND -> x & y;
      case OR -> x | y;
      case XOR -> x ^ y;
      case EQUAL_TO -> x == y;
      case NOT_EQUAL_TO -> x != y;
      case LESS_THAN -> x < y;
      case LESS_THAN_EQUAL -> x <= y;
      case GREATER_THAN -> x > y;
      case GREATER_THAN_EQUAL -> x >= y;
      default -> throw new UnsupportedOperationException("This cannot be evaluated: " + tree);
    };
    boolean isLong = a instanceof Long || b instanceof Long;
    return result instanceof Long l && !isLong ? (Object) l.intValue() : result;
  }

  private Value cast(Value value, PrimitiveTypeTree type) {
    Object from = java(value);
    if (from instanceof Boolean) return unbox(value);
    if (from instanceof Character c) from = (int) c;
    if (!(from instanceof Number n)) throw new IllegalArgumentException("Not a number");
    boolean isWhole = !(n instanceof Double || n instanceof Float);
    int asInt = isWhole ? n.intValue() : (int) n.doubleValue();
    return switch (type.getPrimitiveTypeKind()) {
      case INT -> vm.mirrorOf(asInt);
      case LONG -> vm.mirrorOf(isWhole ? n.longValue() : (long) n.doubleValue());
      case DOUBLE -> vm.mirrorOf(n.doubleValue());
      case FLOAT -> vm.mirrorOf(n.floatValue());
      case SHORT -> vm.mirrorOf((short) asInt);
      case BYTE -> vm.mirrorOf((byte) asInt);
      case CHAR -> vm.mirrorOf((char) asInt);
      default -> throw new IllegalArgumentException("Not a number");
    };
  }

  // Values --------------------------------------------------------------------

  static Value unbox(Value value) {
    return value instanceof ObjectReference object && BOXES.containsValue(object.referenceType().name())
        ? object.getValue(object.referenceType().fieldByName("value")) : value;
  }

  /** Primitives, boxes and strings as the same thing in this JVM; anything else as it is. */
  private static Object java(Value value) {
    return switch (unbox(value)) {
      case null -> null;
      case StringReference v -> v.value();
      case BooleanValue v -> v.value();
      case CharValue v -> v.value();
      case ByteValue v -> v.value();
      case ShortValue v -> v.value();
      case IntegerValue v -> v.value();
      case LongValue v -> v.value();
      case FloatValue v -> v.value();
      case DoubleValue v -> v.value();
      case Value v -> v;
    };
  }

  private Value mirror(Object value) {
    return switch (value) {
      case null -> null;
      case String v -> keep(vm.mirrorOf(v));
      case Boolean v -> vm.mirrorOf(v);
      case Character v -> vm.mirrorOf(v);
      case Integer v -> vm.mirrorOf(v);
      case Long v -> vm.mirrorOf(v);
      case Float v -> vm.mirrorOf(v);
      case Double v -> vm.mirrorOf(v);
      default -> throw new IllegalArgumentException(value.toString());
    };
  }

  /** Keeps an object that only this expression knows from being garbage collected before it is used. */
  private Value keep(Value value) {
    if (value instanceof ObjectReference object) {
      object.disableCollection();
      kept.add(object);
    }
    return value;
  }
}
