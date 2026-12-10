# Voicecribe

macOS 上的系統級語音輸入工具，操作方式參考 Typeless：在任何 App 裡**按一下 Fn 開始說話，再按一下 Fn 結束**，Voicecribe 會把語音轉成文字，用本地 LLM 潤飾後，直接輸入到游標位置。

- 語音轉文字：本地 Transcribe 2 模型（API 尚未串接，目前用 Mock）
- AI 潤飾：本地 LLM，使用 OpenAI 相容 API（Ollama、vLLM、LM Studio、llama.cpp server 皆可）
- 需求：macOS 14 Sonoma 以上、Xcode 15 以上

## 功能（MVP）

| 功能 | 說明 |
| --- | --- |
| 一鍵聽寫 | 按一下觸發鍵（預設 Fn）開始錄音，再按一下結束並轉寫；錄音或轉寫中按 Esc 取消 |
| 浮動膠囊 | 畫面底部中央顯示波形、錄音秒數與處理狀態，不會搶走目前 App 的焦點 |
| 插入文字 | 透過剪貼簿 + ⌘V 插入到游標位置，之後會還原原本的剪貼簿內容 |
| AI 潤飾 | 去除贅字、處理改口、口述列點時自動排成條列、依前景 App 調整語氣（Email 正式、聊天口語、程式編輯器精簡）；失敗或逾時會改插入原始轉寫 |
| 首頁 | 聽寫字數、節省時間、平均速度、連續使用天數、最近的聽寫 |
| 歷史紀錄 | 依日期分組、搜尋、複製（潤飾後或原始轉寫）、刪除 |
| 字典 | 自訂專有名詞，同時提供給 STT（hints）與 LLM（拼寫規則） |
| 設定 | 觸發鍵、麥克風、錄音上限、STT 與 LLM 位址、語言、開機啟動等 |

## 建置與執行

```bash
brew install xcodegen
```

```bash
xcodegen
```

```bash
open Voicecribe.xcodeproj
```

在 Xcode 選 `Voicecribe` scheme，按 ⌘R 執行。

> **建議設定簽章 Team**：Xcode → Voicecribe target → Signing & Capabilities → Team 選你的 Apple ID（免費帳號也可以）。
> 用預設的「Sign to Run Locally」時，每次重新編譯後簽章都會改變，macOS 會要求你重新授權「輔助使用」
> （到系統設定把 Voicecribe 從清單移除後再加回來）。

### 第一次啟動

App 會開啟引導畫面：

1. **麥克風**：允許錄音。
2. **輔助使用**：系統設定 › 隱私權與安全性 › 輔助使用，打開 Voicecribe。全域快捷鍵、Esc 取消與模擬貼上都需要這個權限。
3. **🌐 鍵**：系統設定 › 鍵盤 › 「按下 🌐 鍵時」設為「不執行任何動作」。不想用 Fn 的話，可以在設定裡改成右 Option 或右 Command。
4. 在引導頁的輸入框試一次聽寫。

之後 App 只會常駐在選單列。點選單列圖示 › 開啟 Voicecribe… 可以回到主視窗。

### 單元測試

核心邏輯放在不依賴 AppKit 的 Swift Package，可以單獨測試：

```bash
cd Packages/VoicecribeCore && swift test
```

## 設定本地 LLM

到 設定 › AI 潤飾 填入：

| 欄位 | Ollama 範例 | vLLM 範例 |
| --- | --- | --- |
| API 位址 | `http://localhost:11434/v1` | `http://<伺服器>:8000/v1` |
| 模型名稱 | `qwen2.5:7b-instruct` | 啟動 vLLM 時的 `--served-model-name` |

按「測試連線」會用一句範例文字測試潤飾結果。中文潤飾建議使用 Qwen2.5 7B Instruct 以上的模型；推理模型輸出的 `<think>` 區塊會被自動移除。

## 串接 Transcribe 2 API

目前 `TranscribeHTTPProvider.transcribe` 會丟出 `notImplemented`，設定裡預設開啟「使用 Mock 轉寫」。拿到 API 規格後：

1. 在 `Packages/VoicecribeCore/Sources/VoicecribeCore/STT/STTProvider.swift` 實作 `TranscribeHTTPProvider.transcribe(_:)`。
   - `request.audio.wavData`：16 kHz、16-bit、單聲道 WAV
   - `request.language`：`auto`、`zh-TW`、`en`
   - `request.hints`：字典詞彙（如果模型支援 prompt 或 hotwords）
2. 在設定裡關閉「使用 Mock 轉寫」，並填入伺服器位址。

App 的其他部分只依賴 `STTProvider` protocol，不需要修改。

## 專案結構

```
project.yml                     XcodeGen 專案設定（Info.plist、entitlements 由它產生）
App/                            macOS App（AppKit + SwiftUI）
  AppDelegate.swift             進入點、選單列、主視窗、主選單
  AppCoordinator.swift          聽寫狀態機：idle → recording → processing → 插入
  Hotkey/HotkeyMonitor.swift    CGEventTap：單獨按一下觸發鍵、Esc 取消
  Audio/AudioRecorder.swift     AVAudioEngine 錄音，轉成 16 kHz 單聲道；列出麥克風
  Insert/TextInserter.swift     剪貼簿 + ⌘V 插入，並還原剪貼簿
  Overlay/                      底部浮動膠囊（NSPanel + SwiftUI 波形）
  Permissions/                  麥克風與輔助使用權限
  State/AppState.swift          設定、歷史紀錄、字典（JSON 檔）
  UI/                           首頁、歷史紀錄、字典、設定、引導
Packages/VoicecribeCore/        純 Swift 核心邏輯與單元測試
  STT/                          STTProvider、Mock、Transcribe 2 空殼
  Polish/                       Prompt 組裝、OpenAI 相容 client
  Pipeline/                     轉寫 → 潤飾（含逾時與失敗時的備援）
  Stats/                        字數、WPM、節省時間、連續天數
  Store/                        JSON 儲存、歷史紀錄操作
```

資料存放在 `~/Library/Application Support/Voicecribe/`（`settings.json`、`history.json`、`dictionary.json`）。

## 已知限制

- 插入文字使用 ANSI 鍵盤上 V 的鍵位送出 ⌘V；使用 Dvorak 等非 QWERTY 配置時可能需要調整。
- 找不到可輸入的欄位時，目前仍會送出 ⌘V；文字會留在歷史紀錄，也可以從選單列複製。
- 尚未實作：選取文字後用語音下指令改寫或翻譯、App 簽章與公證。
