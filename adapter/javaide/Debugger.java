package javaide;

import com.sun.jdi.AbsentInformationException;
import com.sun.jdi.Bootstrap;
import com.sun.jdi.Location;
import com.sun.jdi.Method;
import com.sun.jdi.ReferenceType;
import com.sun.jdi.StackFrame;
import com.sun.jdi.ThreadReference;
import com.sun.jdi.VMDisconnectedException;
import com.sun.jdi.VirtualMachine;
import com.sun.jdi.connect.Connector;
import com.sun.jdi.connect.IllegalConnectorArgumentsException;
import com.sun.jdi.connect.ListeningConnector;
import com.sun.jdi.event.BreakpointEvent;
import com.sun.jdi.event.ClassPrepareEvent;
import com.sun.jdi.event.EventSet;
import com.sun.jdi.event.StepEvent;
import com.sun.jdi.event.VMStartEvent;
import com.sun.jdi.request.BreakpointRequest;
import com.sun.jdi.request.EventRequest;
import com.sun.jdi.request.StepRequest;
import com.sun.source.tree.ExpressionTree;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.CompletableFuture;

/** One debuggee: launches it, and translates between JDI and DAP. */
final class Debugger {
  private static final List<String> LIBRARIES = List.of("java.*", "javax.*", "jdk.*", "sun.*", "com.sun.*");

  private static final class Breakpoint {
    final long id;
    final int line;
    final String condition;
    final List<BreakpointRequest> requests = new ArrayList<>();
    ExpressionTree parsedCondition;

    Breakpoint(long id, int line, String condition) {
      this.id = id;
      this.line = line;
      this.condition = condition;
    }

    Map<String, Object> describe() {
      return requests.isEmpty()
          ? Map.of("id", id, "line", line, "verified", false, "message", "No loaded class has code on this line yet")
          : Map.of("id", id, "line", line, "verified", true);
    }
  }

  private final Map<String, List<Breakpoint>> breakpoints = new HashMap<>();
  private final Set<String> watchedSources = new HashSet<>();
  private final Map<String, String> sourceFiles = new HashMap<>();
  private final Variables variables = new Variables();
  private List<String> sourcePaths = List.of();
  private long nextBreakpoint = 1;
  private final CompletableFuture<Optional<ProcessHandle>> process = new CompletableFuture<>();
  private volatile VirtualMachine vm;
  private EventSet start;
  private boolean configured;
  private volatile boolean attached;

  synchronized Map<String, Object> handle(String command, Map<String, Object> args) throws Exception {
    switch (command) {
      case "initialize" -> {
        return Map.of("supportsConfigurationDoneRequest", true, "supportsTerminateRequest", true,
            "supportsConditionalBreakpoints", true);
      }
      case "launch" -> launch(args);
      case "attach" -> attach(args);
      case "configurationDone" -> {
        configured = true;
        if (start != null) start.resume();
      }
      case "setBreakpoints" -> {
        return setBreakpoints(args);
      }
      case "threads" -> {
        return Map.of("threads", vm.allThreads().stream()
            .filter(t -> t.threadGroup() == null || !t.threadGroup().name().equals("system")) // the JVM's own
            .map(t -> Map.<String, Object>of("id", t.uniqueID(), "name", t.name())).toList());
      }
      case "stackTrace" -> {
        return stackTrace(args);
      }
      case "scopes" -> {
        return Map.of("scopes", List.of(
            Map.of("name", "Locals", "variablesReference", number(args, "frameId"), "expensive", false)));
      }
      case "variables" -> {
        return Map.of("variables", variables.children(number(args, "variablesReference")));
      }
      case "evaluate" -> {
        return variables.evaluate((String) args.get("expression"), (Long) args.get("frameId"));
      }
      case "continue" -> {
        variables.clear();
        vm.resume();
        return Map.of("allThreadsContinued", true);
      }
      case "next" -> step(args, StepRequest.STEP_OVER);
      case "stepIn" -> step(args, StepRequest.STEP_INTO);
      case "stepOut" -> step(args, StepRequest.STEP_OUT);
      case "pause" -> {
        vm.suspend();
        stopped("pause", thread(args), List.of());
      }
      case "terminate", "disconnect" -> kill();
      case "setExceptionBreakpoints" -> {}
      default -> throw new UnsupportedOperationException(command + " is not supported");
    }
    return Map.of();
  }

  /** Ends the program, or only leaves it if it was running before. */
  void kill() {
    try {
      if (vm != null && attached) vm.dispose();
      else if (vm != null) vm.exit(1); // a Gradle daemon started it, it is not below the process in the terminal
    } catch (VMDisconnectedException e) {
      // ended already
    }
    process.getNow(Optional.empty()).ifPresent(running -> {
      running.descendants().forEach(ProcessHandle::destroyForcibly);
      running.destroyForcibly();
    });
  }

  // Launching -----------------------------------------------------------------

  /**
   * Has the editor run a command in its terminal, in which @ADDRESS@ stands for where a JVM started by it
   * (or by the build tool it runs) has to connect to be debugged. That can be long after the command
   * started, or never.
   */
  private void launch(Map<String, Object> args) throws Exception {
    sourcePaths = strings(args, "sourcePaths");
    var connector = Bootstrap.virtualMachineManager().listeningConnectors().stream()
        .filter(c -> c.name().equals("com.sun.jdi.SocketListen")).findFirst().orElseThrow();
    var options = connector.defaultArguments();
    options.get("localAddress").setValue("127.0.0.1");
    String listening = connector.startListening(options);
    String address = "127.0.0.1:" + listening.substring(listening.lastIndexOf(':') + 1);

    var command = strings(args, "command").stream().map(part -> part.replace("@ADDRESS@", address)).toList();
    // An empty Lua table arrives as a list
    var environment = args.get("environment") instanceof Map<?, ?> map ? map : Map.of();
    Main.request("runInTerminal", Map.of("args", command, "cwd", args.get("cwd"), "env", environment));
    Thread.ofPlatform().daemon().start(() -> {
      awaitExit(process.join());
      stopListening(connector, options); // ends a pending accept()
    });
    Thread.ofPlatform().name("events").start(() -> {
      try {
        VirtualMachine connected = connector.accept(options);
        stopListening(connector, options);
        run(connected);
      } catch (IOException | IllegalConnectorArgumentsException e) {
        // the command ended without starting a JVM to debug: its output tells why
      }
      awaitExit(process.join());
      Main.event("terminated", Map.of());
    });
  }

  /** The answer to runInTerminal. */
  void started(Map<String, Object> response) {
    if (Boolean.TRUE.equals(response.get("success"))) {
      process.complete(ProcessHandle.of(number(Main.asMap(response.get("body")), "processId")));
    } else {
      process.complete(Optional.empty());
    }
  }

  /** ProcessHandle.onExit() can take seconds to notice for a process that is not our child. */
  private static void awaitExit(Optional<ProcessHandle> process) {
    try {
      while (process.isPresent() && process.get().isAlive()) Thread.sleep(50);
    } catch (InterruptedException e) {
      // nobody does that
    }
  }

  private void attach(Map<String, Object> args) throws Exception {
    sourcePaths = strings(args, "sourcePaths");
    var connector = Bootstrap.virtualMachineManager().attachingConnectors().stream()
        .filter(c -> c.name().equals("com.sun.jdi.SocketAttach")).findFirst().orElseThrow();
    var options = connector.defaultArguments();
    options.get("hostname").setValue(args.get("host").toString());
    options.get("port").setValue(args.get("port").toString());
    options.get("timeout").setValue("3000");
    VirtualMachine connected;
    try {
      connected = connector.attach(options);
    } catch (IOException e) {
      throw new IOException("Nothing to debug at " + args.get("host") + ":" + args.get("port") + " (" + e.getMessage() + ")");
    }
    attached = true;
    Thread.ofPlatform().name("events").start(() -> {
      run(connected);
      Main.event("terminated", Map.of());
    });
  }

  private static void stopListening(ListeningConnector connector, Map<String, Connector.Argument> options) {
    try {
      connector.stopListening(options);
    } catch (IOException | IllegalConnectorArgumentsException e) {
      // stopped already
    }
  }

  // Events --------------------------------------------------------------------

  private void run(VirtualMachine connected) {
    synchronized (this) {
      vm = connected;
    }
    Main.event("initialized", Map.of());
    try {
      while (true) {
        EventSet events = vm.eventQueue().remove();
        if (!handle(events)) events.resume();
      }
    } catch (VMDisconnectedException | InterruptedException e) {
      // the program ended
    }
  }

  /** Returns whether the program stays suspended. */
  private synchronized boolean handle(EventSet events) {
    ThreadReference thread = null;
    String reason = "step";
    var hits = new ArrayList<Object>();
    for (var event : events) {
      switch (event) {
        case VMStartEvent e -> {
          start = events;
          return !configured;
        }
        case ClassPrepareEvent e -> prepared(e.referenceType());
        case BreakpointEvent e -> {
          var breakpoint = (Breakpoint) e.request().getProperty("breakpoint");
          if (!holds(breakpoint, e.thread())) continue;
          thread = e.thread();
          reason = "breakpoint";
          hits.add(breakpoint.id);
        }
        case StepEvent e -> thread = e.thread();
        default -> {}
      }
    }
    if (thread == null) return false;
    vm.eventRequestManager().deleteEventRequests(List.copyOf(vm.eventRequestManager().stepRequests()));
    stopped(reason, thread, hits);
    return true;
  }

  private static boolean holds(Breakpoint breakpoint, ThreadReference thread) {
    if (breakpoint.condition == null) return true;
    try (var evaluator = new Evaluator(thread, 0)) {
      if (breakpoint.parsedCondition == null) breakpoint.parsedCondition = Evaluator.parse(breakpoint.condition);
      return evaluator.isTrue(breakpoint.parsedCondition);
    } catch (VMDisconnectedException e) {
      throw e;
    } catch (Exception e) { // stop, so that it is noticed
      Main.event("output", Map.of("category", "stderr", "output",
          "Condition of the breakpoint on line " + breakpoint.line + ": " + e.getMessage() + "\n"));
      return true;
    }
  }

  private void stopped(String reason, ThreadReference thread, List<Object> hits) {
    variables.clear();
    Main.event("stopped", Map.of("reason", reason, "threadId", thread.uniqueID(),
        "allThreadsStopped", true, "hitBreakpointIds", hits));
  }

  private void step(Map<String, Object> args, int depth) {
    var manager = vm.eventRequestManager();
    manager.deleteEventRequests(List.copyOf(manager.stepRequests()));
    var request = manager.createStepRequest(thread(args), StepRequest.STEP_LINE, depth);
    LIBRARIES.forEach(request::addClassExclusionFilter);
    request.addCountFilter(1);
    request.enable();
    variables.clear();
    vm.resume();
  }

  // Breakpoints ---------------------------------------------------------------

  private Map<String, Object> setBreakpoints(Map<String, Object> args) {
    String path = Main.asMap(args.get("source")).get("path").toString().replace('\\', '/');
    var manager = vm.eventRequestManager();
    for (var old : breakpoints.getOrDefault(path, List.of())) manager.deleteEventRequests(old.requests);

    var wanted = new ArrayList<Breakpoint>();
    for (Object item : (List<?>) args.getOrDefault("breakpoints", List.of())) {
      var breakpoint = Main.asMap(item);
      wanted.add(new Breakpoint(nextBreakpoint++, (int) number(breakpoint, "line"), (String) breakpoint.get("condition")));
    }
    breakpoints.put(path, wanted);

    if (!wanted.isEmpty()) {
      String name = path.substring(path.lastIndexOf('/') + 1);
      if (watchedSources.add(name)) {
        // The second one stays on while an expression is evaluated, when nothing may suspend the program
        for (int policy : new int[] {EventRequest.SUSPEND_ALL, EventRequest.SUSPEND_NONE}) {
          var request = manager.createClassPrepareRequest();
          request.addSourceNameFilter(name);
          request.setSuspendPolicy(policy);
          request.enable();
        }
      }
      for (var type : vm.allClasses()) {
        if (type.isPrepared() && comesFrom(type, path)) for (var breakpoint : wanted) bind(type, breakpoint);
      }
    }
    return Map.of("breakpoints", wanted.stream().map(Breakpoint::describe).toList());
  }

  private void prepared(ReferenceType type) {
    breakpoints.forEach((path, list) -> {
      if (!comesFrom(type, path)) return;
      for (var breakpoint : list) {
        boolean pending = breakpoint.requests.isEmpty();
        bind(type, breakpoint);
        if (pending && !breakpoint.requests.isEmpty()) {
          Main.event("breakpoint", Map.of("reason", "changed", "breakpoint", breakpoint.describe()));
        }
      }
    });
  }

  private void bind(ReferenceType type, Breakpoint breakpoint) {
    try {
      var methods = new HashSet<Method>(); // a line can hold code of a method and of its lambdas
      for (Location location : type.locationsOfLine(breakpoint.line)) {
        if (!methods.add(location.method())) continue;
        if (breakpoint.requests.stream().anyMatch(r -> r.location().equals(location))) continue;
        var request = vm.eventRequestManager().createBreakpointRequest(location);
        request.putProperty("breakpoint", breakpoint);
        request.setSuspendPolicy(EventRequest.SUSPEND_ALL);
        request.enable();
        breakpoint.requests.add(request);
      }
    } catch (AbsentInformationException e) {
      // compiled without line numbers
    }
  }

  private static boolean comesFrom(ReferenceType type, String path) {
    String name = type.name();
    String folder = "/" + name.substring(0, name.lastIndexOf('.') + 1).replace('.', '/');
    if (!path.substring(0, path.lastIndexOf('/') + 1).endsWith(folder)) return false;
    try {
      return path.endsWith(folder + type.sourceName());
    } catch (AbsentInformationException e) {
      return false;
    }
  }

  // Stack ---------------------------------------------------------------------

  private Map<String, Object> stackTrace(Map<String, Object> args) throws Exception {
    var thread = thread(args);
    int total = thread.frameCount();
    int from = args.get("startFrame") instanceof Long n ? (int) (long) n : 0;
    int levels = args.get("levels") instanceof Long n && n > 0 ? (int) (long) n : total;
    var frames = new ArrayList<Object>();
    for (int depth = from; depth < Math.min(total, from + levels); depth++) {
      frames.add(describe(thread.frame(depth), variables.frame(thread, depth)));
    }
    return Map.of("stackFrames", frames, "totalFrames", (long) total);
  }

  private Map<String, Object> describe(StackFrame frame, long id) {
    var location = frame.location();
    String type = location.declaringType().name();
    var result = new HashMap<String, Object>();
    result.put("id", id);
    result.put("name", type.substring(type.lastIndexOf('.') + 1) + "." + location.method().name());
    result.put("line", (long) Math.max(location.lineNumber(), 0));
    result.put("column", 0L);
    String file = sourceFile(location);
    if (file.isEmpty()) result.put("presentationHint", "subtle");
    else result.put("source", Map.of("name", Path.of(file).getFileName().toString(), "path", file));
    return result;
  }

  private String sourceFile(Location location) {
    try {
      return sourceFiles.computeIfAbsent(location.sourcePath(), relative -> sourcePaths.stream()
          .map(root -> Path.of(root, relative)).filter(Files::exists).map(Path::toString).findFirst().orElse(""));
    } catch (AbsentInformationException e) {
      return "";
    }
  }

  // Arguments -----------------------------------------------------------------

  private ThreadReference thread(Map<String, Object> args) {
    long id = number(args, "threadId");
    return vm.allThreads().stream().filter(t -> t.uniqueID() == id).findFirst()
        .orElseThrow(() -> new IllegalArgumentException("The thread has ended"));
  }

  private static long number(Map<String, Object> args, String key) {
    return (Long) args.get(key);
  }

  private static List<String> strings(Map<String, Object> args, String key) {
    // An empty Lua table arrives as an object
    return args.get(key) instanceof List<?> list ? list.stream().map(Object::toString).toList() : List.of();
  }
}
