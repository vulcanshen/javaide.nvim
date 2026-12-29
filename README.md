# javaide.nvim

[![License](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

**Language**: English · [繁體中文](README-zh_TW.md)

**Java in LazyVim the way an IDE does it: completion, navigation, refactoring, running and debugging, from one plugin.**

> Early days: so far only tested on macOS (Apple Silicon) with Neovim 0.13.

## Features

- **One plugin to install**: the language server, the debugger and the plugins it needs are set up for you.
- **Run and debug a `main`, a test or a build task**: down to a single test method, and `bootRun` or `spring-boot:run`.
- **Your build stays in charge**: tests and tasks run through the project's own Maven or Gradle.
- **Variables you can read**: a List or a Map shows what is in it, not its internal fields.
- **IntelliJ IDEA's function keys**, with `<leader>r` keys beside them.

## Install

You need [LazyVim](https://www.lazyvim.org), `curl`, `tar`, `rg`, and:

- **JDK 25 or newer**, to run the language server.
- **The JDK your project uses**. It can be an older one, and is found in SDKMAN, Homebrew and the usual system locations.

Create `~/.config/nvim/lua/plugins/javaide.lua`:

```lua
return { "vulcanshen/javaide.nvim", opts = {} }
```

The first time you open a Java file, the language server is downloaded from eclipse.org and its checksum verified. If
something does not work, start with `:checkhealth javaide`.

## Keys

All in normal mode.

| Key | Or | What it does |
|---|---|---|
| `Shift+F10` | `<leader>rr` | Run |
| `Shift+F9` | `<leader>rd` | Debug |
| `Ctrl+F2` | `<leader>rs` | Stop |
| | `<leader>rc` | Choose which `main` to run |
| `Ctrl+F8` | `<leader>rb` | Toggle a breakpoint |
| `F7` / `F8` / `Shift+F8` | | Step into / over / out |
| `F9` | | Resume, or start debugging |
| `Alt+5` | `<leader>ru` | Show or hide the debug panel |
| | `<leader>rt` | Run the test under the cursor, or the whole class when the cursor is not in a test method |
| | `<leader>rT` | Debug the test under the cursor |
| | `<leader>rm` | Pick a Maven or Gradle task and run it |

Completion, navigation, renaming and so on keep LazyVim's own keys (`gd`, `gr`, `<leader>ca`, `<leader>cr`…).

The first run asks which `main` to start. After that, Run and Debug repeat whatever you ran last, be it a `main`, a test
or a task, until you pick something else or restart Neovim.

## Supported projects

- Maven (`pom.xml`), including multi-module projects.
- Gradle, with build scripts in Groovy (`build.gradle`) or Kotlin (`build.gradle.kts`). Kotlin source code is not
  supported.

Tests and tasks use the project's wrapper if it has one, and its own settings. With Maven you can debug tests and
`spring-boot:run`; with Gradle, tests and the tasks that start a program, such as `run` and `bootRun`.

## Limitations

- Test results are plain text, there is no test tree.
- Program arguments, JVM options and environment variables cannot be set yet.
- While debugging you can look at variables and fields (`a.b.c`), but not evaluate `a + b` or call methods.
- No conditional breakpoints, and no attaching to a program that is already running.
- A program being debugged cannot read from the keyboard. Use Run for that.
- A project cannot be open in two Neovims at the same time.
- Gradle projects get a `bin/` folder. Add it to your `.gitignore`.
- No Windows support.

## How it works

- `lazy.lua` declares the plugins it needs, and lazy.nvim installs them.
- `lua/javaide/server.lua` installs and starts the Eclipse JDT Language Server. It also compiles the code and provides the
  classpath, so debugging a `main` does not wait for Maven or Gradle.
- `lua/javaide/run.lua` picks what to run, and runs or debugs it.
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
