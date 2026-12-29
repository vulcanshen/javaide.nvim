# javaide.nvim

[![License](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

**Language**: English · [繁體中文](README-zh_TW.md)

**Java in LazyVim the way an IDE does it: completion, navigation, refactoring, running and debugging. One line installs it all.**

> Early days: tested so far on macOS (Apple Silicon) and Ubuntu 24.04 (x86 and ARM), with Neovim 0.13.

![javaide.nvim: a new Spring Boot project, a controller written with completion, a breakpoint that a curl request stops at, its variables, an evaluated expression and the response](docs/demo.gif)

## Install with one line

Create `~/.config/nvim/lua/plugins/javaide.lua` with this line, restart Neovim and open a Java file:

```lua
return { "vulcanshen/javaide.nvim", opts = {} }
```

That is all. There are no other plugins to find, install and wire together. You get, already set up:

- **The language server**: Eclipse JDT Language Server, downloaded from eclipse.org the first time you open a Java file,
  its checksum verified.
- **Lombok support**.
- **The debugger**, which is part of this plugin.
- **The plugins it builds on**: nvim-jdtls, nvim-dap, nvim-dap-ui and the Java parser for nvim-treesitter.
- **The keys**, and the JDKs on your computer: those from SDKMAN, Homebrew and the usual system locations are found.

What you need to have:

- [LazyVim](https://www.lazyvim.org), `curl`, `tar` and `rg`.
- **JDK 25 or newer**, to run the language server. Your project can use an older one.

If something does not work, start with `:checkhealth javaide`.

## Features

- **Run and debug a `main`, a test or a build task**: down to a single test method, and `bootRun` or `spring-boot:run`.
- **Your build stays in charge**: tests and tasks run through the project's own Maven or Gradle.
- **Remote debugging**: attach to a program that is already running, in another terminal, a container or on another machine.
- **Variables you can read**: a List or a Map shows what is in it, not its internal fields.
- **IntelliJ IDEA's function keys**, with `<leader>r` keys beside them.

## Keys

All in normal mode.

| Key | Or | What it does |
|---|---|---|
| `Shift+F10` | `<leader>rr` | Run |
|  | `<leader>rt` | Run the test under the cursor, or the whole class when the cursor is not in a test method |
| | `<leader>rl` | Go to the list of test results, and back |
|  | `<leader>rm` | Pick a Maven or Gradle task and run it |
|  | `<leader>rc` | Choose which `main` to run |
|  | `<leader>ro` | Set environment variables, JVM options and program arguments |
| `Ctrl+F2` | `<leader>rs`, `<leader>ds` | Stop |
| `Shift+F9` |  | Debug |
| `F9` | `<leader>dc` | Continue, or start debugging |
|  | `<leader>dt` | Debug the test under the cursor |
| `Ctrl+F8` | `<leader>db` | Toggle a breakpoint |
| `F8` | `<leader>dn` | Next line (step over) |
| `F7` | `<leader>di` | Step into |
| `Shift+F8` | `<leader>do` | Step out |
|  | `<leader>de` | Show the value of the variable under the cursor, or of the selection |
|  | `<leader>dx` | Type an expression and evaluate it |
|  | `<leader>dw` | Set a condition: only stop when it is true |
|  | `<leader>dv` | Go to the list of variables, and back |
| | `<leader>df` | Go to the threads and frames, and back. `Enter` goes to the code of a frame |
| | `<leader>dk` | Go to the terminal of the program, ready to type, and back |
| | `<leader>da` | Remote debugging: attach to a running JVM |
| | `<leader>sc` | Search for a class: those of the project first, then libraries and the JDK |
| `Alt+5` | `<leader>du` | Show or hide the panel |

While the program is stopped in the debugger, a single key is enough in Java files:

| Key | What it does |
|---|---|
| `n` | Next line (step over) |
| `i` | Step into |
| `o` | Step out |
| `c` | Continue |

They do what they usually do again as soon as the program runs or has ended. To edit while it is stopped, use `a`.

When tests have run, their results are listed beside the output, failures first. `Enter` goes to the line that failed, or
to the test if it passed.

`<leader>sc` is only changed in Java files. LazyVim's command history is also on `<leader>:`.

While the program runs, only its terminal is shown at the bottom. When it stops, the variables appear next to it and the threads on the right. In each of them, `<leader>wm` (from LazyVim) zooms in and out.

In the list of variables, `Enter` expands or collapses, and `q` closes the panel. In the window of Run, `q` stops the
program and closes the window.

Java files are not formatted when you save them, so that the style of your project stays as it is. `<leader>cf` formats
one.

Completion, navigation, renaming and so on keep LazyVim's own keys (`gd`, `gr`, `<leader>ca`, `<leader>cr`…).

The first run asks which `main` to start. After that, Run and Debug repeat whatever you ran last, be it a `main`, a test
or a task, until you pick something else or restart Neovim.

## Run options

`<leader>ro` opens the options of the project, one per line, no quotes needed:

```ini
[env]
SPRING_PROFILES_ACTIVE=dev

[vm]
-Xmx2g

[args]
--server.port=9090
```

Environment variables are used for everything you run. JVM options and program arguments are only used for a `main`;
for tests and tasks, set them in Maven or Gradle. The file is kept in Neovim's data folder and not in the project, so it
cannot be committed by accident. It is not encrypted.

## Remote debugging

Debug a program that was not started from Neovim, for example one in another terminal, in a container or on a test
machine. IntelliJ IDEA calls this Remote JVM Debug.

1. Start the program with this JVM option, which makes it listen for a debugger on port 5005:

   ```sh
   java -agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=5005 -jar app.jar
   ```

2. Open a Java file of the same project in Neovim, press `<leader>da` and enter the address, such as `localhost:5005`.
3. Set breakpoints and debug as usual. Stop only disconnects, the program goes on.

- To debug what happens during startup, use `suspend=y`: the program then waits for you to attach.
- With `address=5005`, only the same machine can connect. For a container or another machine, use `address=*:5005`.
  Anyone who can reach this port can run code in the program, so never open it to a network you do not trust.

## Supported projects

- Maven (`pom.xml`), including multi-module projects.
- Gradle, with build scripts in Groovy (`build.gradle`) or Kotlin (`build.gradle.kts`). Kotlin source code is not
  supported.

Tests and tasks use the project's wrapper if it has one, and its own settings. With Maven you can debug tests and
`spring-boot:run`; with Gradle, tests and the tasks that start a program, such as `run` and `bootRun`.

## Limitations

- Expressions can call methods, but not contain lambdas or change variables. Only the current thread runs meanwhile: a
  method that waits for another thread hangs, and Stop is the way out.
- A project cannot be open in two Neovims at the same time.
- Gradle projects get a `bin/` folder. Add it to your `.gitignore`.
- No Windows support.

## How it works

- `lazy.lua` declares the plugins it needs, and lazy.nvim installs them.
- `lua/javaide/server.lua` installs and starts the Eclipse JDT Language Server. It also compiles the code and provides the
  classpath, so debugging a `main` does not wait for Maven or Gradle.
- `lua/javaide/run.lua` picks what to run, and runs or debugs it.
- `lua/javaide/options.lua` reads the run options.
- `lua/javaide/results.lua` reads the test reports and lists the results.
- `lua/javaide/panel.lua` is the panel at the bottom while debugging.
- `lua/javaide/stepping.lua` has the single keys to step with.
- `lua/javaide/build.lua` puts together the Maven and Gradle commands.
- `gradle/javaide.init.gradle` is applied to the Gradle builds it starts. Your project is not changed.
- `adapter/` is the debugger. It only uses JDI, which is part of the JDK, and is compiled on your machine on first use.

## Tests

```sh
tests/run.sh
```

This opens the Maven, Gradle Groovy and Gradle Kotlin projects in `tests/fixtures` in a fresh LazyVim, and goes through
the whole workflow by pressing keys. The first run downloads what it needs to `.tests/`.

## License

[GPL-3.0](LICENSE).

The [Eclipse JDT Language Server](https://github.com/eclipse-jdtls/eclipse.jdt.ls) and
[Lombok](https://projectlombok.org) are not part of this repository. They are downloaded from their official sources to
the user's machine, under their own licenses.

This project is not affiliated with JetBrains. IntelliJ IDEA is a trademark of JetBrains s.r.o.
