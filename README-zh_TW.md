# javaide.nvim

[![License](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

**語言**：[English](README.md) · 繁體中文

**在 LazyVim 裡用 IDE 的方式寫 Java：補全、跳轉、重構、執行、除錯，裝一個 plugin 就好。**

> 還在早期開發階段，目前只在 macOS（Apple Silicon）和 Neovim 0.13 上測試過。

## 特色

- **裝一個就好**：語言伺服器、除錯器和需要的外掛都會自動裝好，不必自己設定。
- **執行與除錯 `main`、測試和建置 task**：包括單一測試方法、`bootRun` 和 `spring-boot:run`。
- **沿用專案的建置方式**：測試和 task 由專案自己的 Maven 或 Gradle 執行。
- **看得懂的變數**：List 和 Map 直接顯示內容，不是一堆內部欄位。
- **IntelliJ IDEA 的功能鍵**：另外也有 `<leader>r` 開頭的按鍵。

## 安裝

需要 [LazyVim](https://www.lazyvim.org)、`curl`、`tar`、`rg`，以及：

- **JDK 25 以上**：執行語言伺服器用。
- **專案自己要用的 JDK**：可以是較舊的版本，會自動從 SDKMAN、Homebrew 和系統的常見位置找到。

新增 `~/.config/nvim/lua/plugins/javaide.lua`：

```lua
return { "vulcanshen/javaide.nvim", opts = {} }
```

第一次打開 Java 檔時，會從 Eclipse 官網下載語言伺服器，並核對 checksum。有問題就執行 `:checkhealth javaide`。

## 按鍵

按鍵都只在一般模式有效。

| 按鍵 | 替代按鍵 | 作用 |
|---|---|---|
| `Shift+F10` | `<leader>rr` | 執行 |
| `Shift+F9` | `<leader>rd` | 除錯 |
| `Ctrl+F2` | `<leader>rs` | 停止 |
| | `<leader>rc` | 選擇要執行哪個 `main` |
| `Ctrl+F8` | `<leader>rb` | 切換中斷點 |
| `F7`／`F8`／`Shift+F8` | | 進入／逐行／跳出 |
| `F9` | | 繼續，沒有在除錯時則開始除錯 |
| `Alt+5` | `<leader>ru` | 開關除錯面板 |
| | `<leader>rt` | 執行游標所在的測試，游標不在測試方法裡就跑整個類別 |
| | `<leader>rT` | 除錯游標所在的測試 |
| | `<leader>rm` | 選擇並執行 Maven 或 Gradle 的 task |

補全、跳轉、改名等沿用 LazyVim 原本的按鍵（`gd`、`gr`、`<leader>ca`、`<leader>cr`…）。

第一次執行時會問要跑哪個 `main`。之後「執行」和「除錯」都會重跑上一次的 `main`、測試或 task，直到換成別的或重開 Neovim。

## 支援的專案

- Maven（`pom.xml`），包含多模組。
- Gradle，Groovy DSL（`build.gradle`）和 Kotlin DSL（`build.gradle.kts`）都可以。這裡指的是建置腳本，不支援用 Kotlin 寫的程式碼。

測試和 task 由專案自己的 Maven 或 Gradle 執行，有 wrapper 就用 wrapper，所以會套用專案原本的設定。Maven 能除錯的是測試和 `spring-boot:run`，Gradle 是測試和 `run`、`bootRun` 這類執行程式的 task。

## 目前的限制

- 測試結果只有文字輸出，沒有樹狀清單。
- 還不能設定程式參數、JVM 參數和環境變數。
- 除錯時只能查看變數和欄位（`a.b.c`），不能計算 `a + b` 或呼叫方法。
- 沒有條件中斷點，也不能連到執行中的程式。
- 除錯中的程式讀不到鍵盤輸入，要輸入時請用「執行」。
- 同一個專案不能同時在兩個 Neovim 裡開啟。
- Gradle 專案會多出 `bin/` 資料夾，請加進 `.gitignore`。
- 不支援 Windows。

## 運作方式

- `lazy.lua`：宣告需要的外掛，由 lazy.nvim 自動安裝。
- `lua/javaide/server.lua`：安裝並啟動 Eclipse JDT Language Server。編譯和 classpath 都由它提供，所以除錯前不必再跑 Maven 或 Gradle。
- `lua/javaide/run.lua`：選擇要跑什麼、執行、除錯。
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
