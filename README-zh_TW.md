# javaide.nvim

[![License](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

**語言**：[English](README.md) · 繁體中文

**在 LazyVim 裡用 IDE 的方式寫 Java：補全、跳轉、重構、執行、除錯，加一行設定就全部裝好。**

> 還在早期開發階段，目前在 macOS（Apple Silicon）、Ubuntu 24.04（x86、ARM）和 Neovim 0.13 上測試過。

![javaide.nvim：建立 Spring Boot 專案、用補全寫 controller、用 curl 呼叫後停在中斷點、看變數、計算運算式、繼續執行並收到回應](docs/demo.gif)

## 一行設定，全部裝好

新增 `~/.config/nvim/lua/plugins/javaide.lua`，貼上這一行，重開 Neovim，再打開 Java 檔：

```lua
return { "vulcanshen/javaide.nvim", opts = {} }
```

這樣就好了，不必到處找外掛一個一個裝，也不必自己把它們串起來。下面這些都會幫你裝好、設定好：

- **語言伺服器**：Eclipse JDT Language Server，第一次打開 Java 檔時從 Eclipse 官網下載，並核對 checksum。
- **Lombok 支援**。
- **除錯器**：這個 plugin 自帶。
- **需要的外掛**：nvim-jdtls、nvim-dap、nvim-dap-ui，以及 nvim-treesitter 的 Java parser。
- **按鍵和 JDK**：按鍵都設定好了，電腦上的 JDK 也會自動從 SDKMAN、Homebrew 和系統的常見位置找到。

要先準備的只有：

- [LazyVim](https://www.lazyvim.org)、`curl`、`tar`、`rg`。
- **JDK 25 以上**：執行語言伺服器用，專案本身可以用較舊的版本。

有問題就執行 `:checkhealth javaide`。

## 特色

- **執行與除錯 `main`、測試和建置 task**：包括單一測試方法、`bootRun` 和 `spring-boot:run`。
- **沿用專案的建置方式**：測試和 task 由專案自己的 Maven 或 Gradle 執行。
- **遠端除錯**：程式已經在另一個終端機、容器或別台機器上執行，也能連上去除錯。
- **看得懂的變數**：List 和 Map 直接顯示內容，不是一堆內部欄位。
- **IntelliJ IDEA 的功能鍵**：另外也有 `<leader>r` 開頭的按鍵。

## 按鍵

按鍵都只在一般模式有效。

| 按鍵 | 替代按鍵 | 作用 |
|---|---|---|
| `Shift+F10` | `<leader>rr` | 執行 |
|  | `<leader>rt` | 執行游標所在的測試，游標不在測試方法裡就跑整個類別 |
| | `<leader>rl` | 移到測試結果清單，再按一次回到原處 |
|  | `<leader>rm` | 選擇並執行 Maven 或 Gradle 的 task |
|  | `<leader>rc` | 選擇要執行哪個 `main` |
|  | `<leader>ro` | 設定環境變數、JVM 參數和程式參數 |
| `Ctrl+F2` | `<leader>rs`、`<leader>ds` | 停止 |
| `Shift+F9` |  | 除錯 |
| `F9` | `<leader>dc` | 繼續，沒有在除錯時則開始除錯 |
|  | `<leader>dt` | 除錯游標所在的測試 |
| `Ctrl+F8` | `<leader>db` | 切換中斷點 |
| `F8` | `<leader>dn` | 執行到下一行 |
| `F7` | `<leader>di` | 進入方法 |
| `Shift+F8` | `<leader>do` | 跳出方法 |
|  | `<leader>de` | 顯示游標所在變數或選取內容的值 |
|  | `<leader>dx` | 輸入一個運算式並計算 |
|  | `<leader>dw` | 設定條件，符合時才停下 |
|  | `<leader>dv` | 移到變數清單，再按一次回到程式碼 |
| | `<leader>df` | 移到執行緒和呼叫堆疊，再按一次回到原處。按 `Enter` 跳到那一層的程式碼 |
| | `<leader>dk` | 移到程式的終端機，可以直接輸入，再按一次回到原處 |
| | `<leader>da` | 遠端除錯：連到執行中的 JVM |
| | `<leader>sc` | 搜尋類別，專案自己的排在前面，接著是套件和 JDK 的 |
| `Alt+5` | `<leader>du` | 開關下方面板 |

程式停在中斷點時，在 Java 檔裡按一個鍵就能走下一步：

| 按鍵 | 作用 |
|---|---|
| `n` | 執行到下一行 |
| `i` | 進入方法 |
| `o` | 跳出方法 |
| `c` | 繼續執行 |

程式繼續跑或結束後，這四個鍵就恢復原本的作用。停住時想修改程式碼，可以按 `a` 進入插入模式。

測試跑完後，輸出旁邊會列出結果，失敗的排在最前面。在清單裡按 `Enter`，會跳到失敗的那一行，或通過的那個測試。

`<leader>sc` 只在 Java 檔裡是搜尋類別。LazyVim 原本放在這裡的指令歷史，用 `<leader>:` 也能開。

程式執行時，下方只有終端機。停下來時，旁邊會出現變數，右邊會出現執行緒。游標移進去後，按 `<leader>wm`（LazyVim 內建）可以放大，再按一次還原。

在變數清單裡，`Enter` 展開或收合，`q` 關閉面板。在「執行」的視窗按 `q`，會停止程式並關閉視窗。

為了不改動專案原本的排版，存檔時不會自動排版 Java 檔。要排版時按 `<leader>cf`。

補全、跳轉、改名等沿用 LazyVim 原本的按鍵（`gd`、`gr`、`<leader>ca`、`<leader>cr`…）。

第一次執行時會問要跑哪個 `main`。之後「執行」和「除錯」都會重跑上一次的 `main`、測試或 task，直到換成別的或重開 Neovim。

## 執行設定

`<leader>ro` 會打開這個專案的設定，一行一項，不必加引號：

```ini
[env]
SPRING_PROFILES_ACTIVE=dev

[vm]
-Xmx2g

[args]
--server.port=9090
```

環境變數會套用到所有執行的項目。JVM 參數和程式參數只用在 `main`，測試和 task 請在 Maven 或 Gradle 裡設定。這個檔案存在 Neovim 的資料夾，不在專案裡，所以不會被 commit；內容沒有加密。

## 遠端除錯

程式不是從 Neovim 啟動的也能除錯，例如在另一個終端機、容器或測試機上執行的程式。IntelliJ IDEA 裡叫做 Remote JVM Debug。

1. 啟動程式時加上這個 JVM 參數，讓它在 5005 port 等除錯器連進來：

   ```sh
   java -agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=5005 -jar app.jar
   ```

2. 在 Neovim 打開同一個專案的 Java 檔，按 `<leader>da`，輸入位址，例如 `localhost:5005`。
3. 照平常的方式下中斷點、除錯。按「停止」只會中斷連線，程式會繼續執行。

- 想查啟動階段的問題，就改用 `suspend=y`，程式會等你連上才開始跑。
- `address=5005` 只有同一台機器連得到。要連容器或別台機器裡的程式，改用 `address=*:5005`。連得到這個 port 的人都能在程式裡執行任意程式碼，所以不要開放給不信任的網路。

## 支援的專案

- Maven（`pom.xml`），包含多模組。
- Gradle，Groovy DSL（`build.gradle`）和 Kotlin DSL（`build.gradle.kts`）都可以。這裡指的是建置腳本，不支援用 Kotlin 寫的程式碼。

測試和 task 由專案自己的 Maven 或 Gradle 執行，有 wrapper 就用 wrapper，所以會套用專案原本的設定。Maven 能除錯的是測試和 `spring-boot:run`，Gradle 是測試和 `run`、`bootRun` 這類執行程式的 task。

## 目前的限制

- 除錯時可以計算運算式、呼叫方法，但不能用 lambda，也不能修改變數。計算時只有目前的執行緒會跑，如果方法要等其他執行緒，就會卡住，這時按「停止」。
- 同一個專案不能同時在兩個 Neovim 裡開啟。
- Gradle 專案會多出 `bin/` 資料夾，請加進 `.gitignore`。
- 不支援 Windows。

## 運作方式

- `lazy.lua`：宣告需要的外掛，由 lazy.nvim 自動安裝。
- `lua/javaide/server.lua`：安裝並啟動 Eclipse JDT Language Server。編譯和 classpath 都由它提供，所以除錯前不必再跑 Maven 或 Gradle。
- `lua/javaide/run.lua`：選擇要跑什麼、執行、除錯。
- `lua/javaide/options.lua`：讀取執行設定。
- `lua/javaide/results.lua`：讀取測試報告並列出結果。
- `lua/javaide/panel.lua`：下方的除錯面板。
- `lua/javaide/stepping.lua`：停在中斷點時的單鍵操作。
- `lua/javaide/build.lua`：組出 Maven 和 Gradle 的指令。
- `gradle/javaide.init.gradle`：執行 Gradle 時才套用的設定，不會改到專案。
- `adapter/`：除錯器，只用 JDK 內建的 JDI，沒有外部套件。第一次使用時在本機編譯。

## 測試

```sh
tests/run.sh
```

在全新的 LazyVim 裡開啟 `tests/fixtures` 的 Maven、Gradle Groovy DSL、Gradle Kotlin DSL 專案，用按鍵走完整個流程。第一次執行會下載需要的東西到 `.tests/`。

## 授權

[GPL-3.0](LICENSE)。

語言伺服器 [Eclipse JDT Language Server](https://github.com/eclipse-jdtls/eclipse.jdt.ls) 和 [Lombok](https://projectlombok.org) 不包含在這個 repo 裡，會從官方來源下載到使用者的電腦，各自適用原本的授權。

本專案與 JetBrains 無關。IntelliJ IDEA 是 JetBrains s.r.o. 的商標。
