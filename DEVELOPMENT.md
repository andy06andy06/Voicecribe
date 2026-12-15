# Voicecribe 開發說明（macOS）

給要修改 Voicecribe 程式碼的開發者。一般安裝與使用方式請見 [README.md](README.md)。

## 開發環境

- macOS 14 Sonoma 以上、Xcode 15 以上（Swift Package 使用 swift-tools 5.9）
- XcodeGen：`brew install xcodegen`
- Xcode 專案由 `project.yml` 產生，`Voicecribe.xcodeproj` 不進 git

## 在 Xcode 裡執行

```bash
xcodegen
```

```bash
open Voicecribe.xcodeproj
```

在 Xcode 選 `Voicecribe` scheme，按 ⌘R 執行。新增或刪除檔案後要重新執行 `xcodegen`。

## 簽章

預設用「Sign to Run Locally」，沒有 Apple 帳號也能編譯，但每次重新編譯簽章都會改變，macOS 會要求重新授權「輔助使用」。改用 Apple Development 憑證簽章，授權在重新編譯後仍然有效。

1. 準備憑證：Xcode › Settings… › Accounts 登入 Apple ID（免費帳號也可以），選取帳號 › Manage Certificates… › ＋ › Apple Development。
2. 在專案根目錄執行，腳本會從鑰匙圈找出 Team ID，寫入 `Config/Local.xcconfig`：

   ```bash
   ./scripts/setup-signing.sh
   ```

   找到多個 Team 時，腳本會列出來，再用參數指定，例如 `./scripts/setup-signing.sh ABCDE12345`。
3. 重新產生專案：

   ```bash
   xcodegen
   ```

4. 到 系統設定 › 隱私權與安全性 › 輔助使用 移除舊的 Voicecribe，然後重設授權紀錄：

   ```bash
   tccutil reset Accessibility com.voicecribe.app
   ```

5. 按 ⌘R 執行，最後再授權一次。

手動做法：把 `Config/Local.xcconfig.example` 複製成 `Config/Local.xcconfig`，填入 Team ID。

`Config/Local.xcconfig` 不會進 git。不要在 Xcode 的 Signing & Capabilities 手動改 Team，重跑 `xcodegen` 會被蓋掉。

## 打包腳本

`./scripts/build-app.sh` 會依序執行：

1. `xcodegen generate`
2. `xcodebuild` 編譯 Release 版。中間檔放在 `~/Library/Caches/Voicecribe/DerivedData`，避開 iCloud 同步的資料夾。
3. 確認 App 內有簡轉繁資料 `s2tw.txt`。
4. 清除延伸屬性，並用 `codesign --verify` 檢查簽章。
5. 複製到 `build/Voicecribe.app`，再安裝到 `/Applications`（沒有寫入權限時改裝到 `~/Applications`）並開啟。

只想編譯、不安裝：`./scripts/build-app.sh --no-install`。

## 發佈下載用的安裝檔

`./scripts/package-dmg.sh` 會產生 `dist/Voicecribe-<版本>.dmg`，給沒有 Xcode 的人下載安裝：

1. 編譯 Release 版，只有 Apple 晶片（`ARCHS=arm64`）。中間檔放在 `~/Library/Caches/Voicecribe/DerivedData-Release`。
2. 一律用本機簽章（ad-hoc）。指令列設定會蓋過 `Config/Local.xcconfig`，所以不會把你的 Apple Development 憑證（裡面有你的名字）簽進去。
3. 檢查 `s2tw.txt`、架構與簽章，再用 `hdiutil` 做成 DMG，裡面附「應用程式」資料夾的捷徑。
4. 印出 SHA-256 與發佈到 GitHub Releases 的步驟。

發佈流程：

1. 改 `project.yml` 的 `CFBundleShortVersionString`（例如 0.1.0 → 0.2.0），commit 並 push。
2. 執行 `./scripts/package-dmg.sh`。
3. 到 GitHub › Releases › Draft a new release，tag 填 `v<版本>`，附上 DMG，發佈。

`dist/` 不會進 git。

沒有 Apple Developer Program（Developer ID ＋公證）時，下載的 App 第一次打開會被 Gatekeeper 擋下，而且本機簽章每次編譯都不同，使用者每次更新後都要重新授權「輔助使用」。README 的「下載安裝」與「更新到新版本」有寫給使用者的步驟。

## 單元測試

核心邏輯放在不依賴 AppKit 的 Swift Package，可以單獨測試：

```bash
cd Packages/VoicecribeCore && swift test
```

## 簡轉繁資料

`Packages/VoicecribeCore/Sources/VoicecribeCore/Text/s2tw.txt` 由 OpenCC 1.4.2 的 `s2tw` 詞典產生，轉換規則寫在 `ChineseConverter.swift`。要更新時（需要 Python 與網路）：

```bash
pip install opencc==1.4.2
python3 scripts/opencc/build_s2tw.py Packages/VoicecribeCore/Sources/VoicecribeCore/Text/s2tw.txt Packages/VoicecribeCore/Tests/VoicecribeCoreTests/Resources/s2tw-golden.tsv
```

腳本會用 30,000 組隨機字串確認轉換結果和 OpenCC 一致，並重新產生測試用的對照資料。Windows 版使用同一份資料與同一支腳本。

## 語音轉文字 API

Voicecribe 呼叫 OpenAI 相容的 `POST {伺服器}/v1/audio/transcriptions`（伺服器位址填到 `/v1` 也可以）。

送出的 multipart 欄位：

| 欄位 | 內容 |
| --- | --- |
| `file` | 16 kHz、16-bit、單聲道 WAV |
| `model` | 設定裡的模型名稱 |
| `response_format` | `json` |
| `language` | 自動偵測時不送；繁體中文送 `zh`；English 送 `en` |
| `transcript_mode` | 固定送 `clean`，請伺服器回傳整理過的逐字稿 |

有 API Key 時以 `Authorization: Bearer <key>` 送出。回應讀取 `{"text": "..."}`。字典詞彙不送給語音轉文字模型，只在潤飾時（「② 文字模型 › 進階設定 › 送出字典詞彙」開啟時）加進文字模型的 system prompt。

App 的其他部分只依賴 `STTProvider` protocol；要換成其他後端，實作這個 protocol 即可。

## 文字模型 API

潤飾和直接問都呼叫 OpenAI 相容的 `POST {伺服器}/v1/chat/completions`，送一則 system 和一則 user 訊息。

| 用途 | `stream` | user 訊息 | 讀取 |
| --- | --- | --- | --- |
| 潤飾 | `false`，15 秒逾時 | `<transcript>` 標籤包住的轉寫文字 | `choices[0].message.content` |
| 直接問 | `true`（SSE） | 問題；有選取文字時前面加「以下是我選取的內容：」和程式碼區塊（最多 8,000 字元） | 每個 `data:` 的 `choices[0].delta.content`，`data: [DONE]` 結束 |

SSE 由 `SSEParser` 以位元組累積、遇到換行才解碼，所以網路分包切在中文字中間也不會亂碼。非 2xx 回應取前 300 位元組當錯誤訊息。

## 專案結構

```
project.yml                     XcodeGen 專案設定（Info.plist、entitlements 由它產生）
Config/Signing.xcconfig         簽章預設值；個人的 Team 放在 Config/Local.xcconfig（不進 git）
Design/AppIcon.svg              App 圖示的原始向量檔
scripts/setup-signing.sh        從鑰匙圈找出 Team ID，產生 Config/Local.xcconfig
scripts/build-app.sh            不用打開 Xcode 的打包與安裝腳本
scripts/package-dmg.sh          打包給別人下載的 DMG（本機簽章、Apple 晶片）
scripts/opencc/                 產生簡轉繁資料的工具
App/                            macOS App（AppKit + SwiftUI）
  AppDelegate.swift             進入點、選單列、主視窗、外觀與 Dock 顯示
  AppCoordinator.swift          聽寫狀態機：idle → recording → processing → 插入／複製卡片；取消與撤銷；直接問的回答串流
  Assets.xcassets/              App 圖示
  Hotkey/HotkeyMonitor.swift    CGEventTap + 兩個 HotkeyMatcher（口述、直接問）：自訂快捷鍵、Esc 取消
  Audio/AudioRecorder.swift     AVAudioEngine 錄音，轉成 16 kHz 單聲道；列出麥克風
  Audio/SystemAudioMuter.swift  語音輸入時把系統輸出靜音
  Insert/TextInserter.swift     剪貼簿 + ⌘V 插入，並還原剪貼簿
  Insert/FocusInspector.swift   用輔助使用 API 判斷焦點是不是可輸入的欄位
  Insert/SelectionGrabber.swift 直接問：讀選取文字（輔助使用 API，讀不到就模擬 ⌘C 再還原剪貼簿）
  Overlay/                      底部浮動膠囊、提示卡片與直接問的回答卡片（NSPanel + SwiftUI）
  Permissions/                  麥克風與輔助使用權限
  State/AppState.swift          設定、歷史紀錄、字典（JSON 檔）
  UI/                           首頁（熱力圖、圓餅圖）、歷史紀錄、字典、設定、快捷鍵錄製、引導
Packages/VoicecribeCore/        純 Swift 核心邏輯與單元測試
  Hotkey/                       HotkeyCombo、HotkeyMatcher
  STT/                          STTProvider、測試用 Mock、Cohere Transcribe（vLLM）client
  LLM/                          文字模型 client（chat completions、SSE 解析）、潤飾與直接問的訊息組合
  Context/                      App 類別（使用情境統計）
  Stats/                        字數、WPM、節省時間、連續天數、熱力圖、類別占比
  Store/                        JSON 儲存、歷史紀錄操作與保留期限
  Text/                         簡轉繁（ChineseConverter、s2tw.txt）
third_party/OpenCC/             OpenCC 的授權條款（Apache License 2.0）
```

資料存放在 `~/Library/Application Support/Voicecribe/`（`settings.json`、`history.json`、`dictionary.json`）。錄音不會存檔。

## 技術上的限制

- 插入文字用 ANSI 鍵盤上 V 的鍵位送出 ⌘V，所以 Dvorak 等非 QWERTY 配置可能需要調整。
- 偵測輸入欄位採保守判斷：拿不到焦點資訊時仍會貼上。
- 只有修飾鍵的快捷鍵要在 1 秒內放開才算「按一下」（`HotkeyMatcher`）。
- 「撤銷」只保留最近一次取消的錄音，而且只存在記憶體中。
- 直接問抓選取文字時，模擬的 ⌘C 同樣用 ANSI 鍵位。
- 尚未實作：翻譯模式、用語音改寫選取文字、字典自動學習、App 公證；Windows 版沒有直接問。
