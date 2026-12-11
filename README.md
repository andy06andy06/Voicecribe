# Voicecribe

macOS 上的系統級語音輸入工具，操作方式參考 Typeless：在任何 App 裡**按一下 Fn 開始說話，再按一下 Fn 結束**，Voicecribe 會把錄音送到你本地的語音轉文字伺服器，把回傳的文字直接輸入到游標位置。

- 語音轉文字：本地 Cohere Transcribe（用 vLLM 架設的 OpenAI 相容 API）。伺服器還沒架好前可以用 Mock。
- AI 潤飾：由你自己的模型服務負責。Voicecribe 不另外呼叫 LLM，直接插入伺服器回傳的文字。
- 需求：macOS 14 Sonoma 以上、Xcode 15 以上

## 功能

| 功能 | 說明 |
| --- | --- |
| 一鍵聽寫 | 按一下快捷鍵（預設 Fn）開始錄音，再按一下結束並轉寫；錄音或轉寫中按 Esc 取消 |
| 自訂快捷鍵 | 可以設定多組快捷鍵：只用修飾鍵（Fn、Right Option、Fn + Left Shift）或修飾鍵加一般鍵（⌃⌥D）；F1–F20 可單獨使用 |
| 浮動膠囊 | 畫面底部中央的黑色膠囊：✕（取消）、波形（沒聲音時是點點）、✓（完成）。處理中顯示「Thinking」。不會搶走目前 App 的焦點 |
| 取消後撤銷 | 取消後出現「轉錄已取消 ［撤銷］」約 4 秒，按撤銷會轉寫剛才的錄音 |
| 簡體轉繁體 | 轉錄結果的簡體字自動轉成繁體（台灣字形），規則和 [OpenCC](https://github.com/BYVoid/OpenCC) 的 `s2tw` 相同，內建在 App 裡，不需要 Python 或網路；可以在設定裡關閉，語音語言設為 English 時不轉換 |
| 插入文字 | 透過剪貼簿 + ⌘V 插入到游標位置，之後還原原本的剪貼簿內容 |
| 沒有輸入欄位 | 焦點不在可輸入的欄位時（例如備忘錄的筆記清單）不貼上，改顯示「複製最後的轉錄」卡片 |
| 首頁 | 口述字數、節省時間、平均口述速度、總口述時間；活躍天數與連續天數熱力圖；依 App 類別的使用情境圓餅圖 |
| 歷史紀錄 | 保存所有轉錄文字（不存錄音），依日期分組、搜尋、隨時複製、刪除；可設定保留期限（永遠／1 年／30 天／7 天） |
| 字典 | 自訂專有名詞；開啟「送出字典詞彙」後當作 prompt 送給語音轉文字伺服器 |
| 設定 | 一般（快捷鍵、語言、轉成繁體中文、音訊、外觀、登入時啟動、在 Dock 中顯示、權限）、服務（語音轉文字伺服器）、關於 |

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

### 固定簽章（建議，只需要做一次）

預設用「Sign to Run Locally」，沒有 Apple 帳號也能編譯，但每次重新編譯簽章都會改變，macOS 會要求重新授權「輔助使用」。改用你的 Apple Development 憑證簽章，授權在重新編譯後仍然有效。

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

### 打包成 App（不用打開 Xcode）

平常使用時不需要打開 Xcode。在專案根目錄執行：

```bash
./scripts/build-app.sh
```

腳本會在背景用 Xcode 的工具編譯 Release 版，把 `Voicecribe.app` 裝到「應用程式」資料夾並開啟。之後就可以從 Launchpad、Spotlight 或「應用程式」資料夾直接點開。更新程式碼後再執行一次，就會覆蓋成新版本。

- Mac 上仍要安裝 Xcode（不用打開），也要有 XcodeGen。
- 建議先完成上面的「固定簽章」。沒有固定簽章時也能打包，但每次重新打包後都要重新授權「輔助使用」。
- 第一次從「應用程式」資料夾開啟時，系統可能會再要求授權一次「輔助使用」和麥克風。
- 編譯的中間檔放在 `~/Library/Caches/Voicecribe/DerivedData`，避開 iCloud 同步的「桌面」和「文件」資料夾（同步會在檔案上加屬性，讓簽章檢查失敗）。
- 只想編譯、不安裝：`./scripts/build-app.sh --no-install`，App 會放在 `build/Voicecribe.app`。
- 換了 App icon 但 Finder 或 Dock 還顯示舊圖示時，是系統的圖示快取還沒更新；登出再登入，或執行 `killall Dock Finder` 即可。

### 第一次啟動

App 會開啟引導畫面：

1. **麥克風**：允許錄音。
2. **輔助使用**：系統設定 › 隱私權與安全性 › 輔助使用，打開 Voicecribe。建議先完成上面的「固定簽章」，否則重新編譯後要再授權。全域快捷鍵、Esc 取消、模擬貼上和偵測輸入欄位都需要這個權限。
3. **🌐 鍵**：系統設定 › 鍵盤 › 「按下 🌐 鍵時」設為「不執行任何動作」。不想用 Fn 的話，可以在 設定 › 一般 › 快捷鍵 改成其他組合。
4. 在引導頁的輸入框試一次聽寫。

之後 App 只會常駐在選單列（除非開啟「在 Dock 中顯示」）。點選單列圖示 › 開啟 Voicecribe… 可以回到主視窗；設定在主視窗左下角的齒輪。

### 單元測試

核心邏輯放在不依賴 AppKit 的 Swift Package，可以單獨測試：

```bash
cd Packages/VoicecribeCore && swift test
```

簡轉繁的資料檔由 OpenCC 的詞典產生。要更新時（需要 Python 與網路）：

```bash
pip install opencc==1.4.2
python3 scripts/opencc/build_s2tw.py Packages/VoicecribeCore/Sources/VoicecribeCore/Text/s2tw.txt Packages/VoicecribeCore/Tests/VoicecribeCoreTests/Resources/s2tw-golden.tsv
```

腳本會用 30,000 組隨機字串確認轉換結果和 OpenCC 一致，並重新產生測試用的對照資料。

## 設定語音轉文字（Cohere Transcribe）

Cohere Transcribe 可以用 vLLM 架成 OpenAI 相容的 `POST /v1/audio/transcriptions`。以 03-2026 版為例：

```bash
vllm serve CohereLabs/cohere-transcribe-03-2026 --trust-remote-code
```

到 設定 › 服務 › 語音轉文字：

1. 關閉「使用 Mock 轉寫」。
2. 伺服器位址填 `http://<伺服器>:8000`（填到 `/v1` 也可以）。
3. 模型名稱填 vLLM 載入的模型名稱。Transcribe 2 的正式名稱請以你實際部署的為準。
4. 伺服器啟動時有加 `--api-key` 的話，填入 API Key。
5. 按「測試連線」：會送出一秒靜音，確認伺服器有回應。

Voicecribe 送出的 multipart 欄位：`file`（16 kHz、16-bit、單聲道 WAV）、`model`、`response_format=json`、`language`（自動偵測時不送；繁體中文送 `zh`）。開啟「送出字典詞彙」時會多送 `prompt`；模型不支援時請關閉。回應讀取 `{"text": "..."}`。

App 的其他部分只依賴 `STTProvider` protocol；要換成其他後端，實作這個 protocol 即可。

## 專案結構

```
project.yml                     XcodeGen 專案設定（Info.plist、entitlements 由它產生）
Config/Signing.xcconfig         簽章預設值；個人的 Team 放在 Config/Local.xcconfig（不進 git）
scripts/setup-signing.sh        從鑰匙圈找出 Team ID，產生 Config/Local.xcconfig
App/                            macOS App（AppKit + SwiftUI）
  AppDelegate.swift             進入點、選單列、主視窗、外觀與 Dock 顯示
  AppCoordinator.swift          聽寫狀態機：idle → recording → processing → 插入／複製卡片；取消與撤銷
  Hotkey/HotkeyMonitor.swift    CGEventTap + HotkeyMatcher：自訂快捷鍵、Esc 取消
  Audio/AudioRecorder.swift     AVAudioEngine 錄音，轉成 16 kHz 單聲道；列出麥克風
  Audio/SystemAudioMuter.swift  語音輸入時把系統輸出靜音
  Insert/TextInserter.swift     剪貼簿 + ⌘V 插入，並還原剪貼簿
  Insert/FocusInspector.swift   用輔助使用 API 判斷焦點是不是可輸入的欄位
  Overlay/                      底部浮動膠囊與提示卡片（NSPanel + SwiftUI）
  Permissions/                  麥克風與輔助使用權限
  State/AppState.swift          設定、歷史紀錄、字典（JSON 檔）
  UI/                           首頁（熱力圖、圓餅圖）、歷史紀錄、字典、設定、快捷鍵錄製、引導
Packages/VoicecribeCore/        純 Swift 核心邏輯與單元測試
  Hotkey/                       HotkeyCombo、HotkeyMatcher
  STT/                          STTProvider、Mock、Cohere Transcribe（vLLM）client
  Context/                      App 類別（使用情境統計）
  Stats/                        字數、WPM、節省時間、連續天數、熱力圖、類別占比
  Store/                        JSON 儲存、歷史紀錄操作與保留期限
  Text/                         簡轉繁（s2tw.txt 由 scripts/opencc/build_s2tw.py 從 OpenCC 詞典產生）
scripts/opencc/                 產生簡轉繁資料的工具
third_party/OpenCC/             OpenCC 的授權條款（Apache License 2.0）
```

資料存放在 `~/Library/Application Support/Voicecribe/`（`settings.json`、`history.json`、`dictionary.json`）。錄音不會存檔。

## 已知限制

- 插入文字使用 ANSI 鍵盤上 V 的鍵位送出 ⌘V；使用 Dvorak 等非 QWERTY 配置時可能需要調整。
- 偵測輸入欄位採保守判斷：拿不到焦點資訊時（部分 Electron 或自繪介面的 App）仍會貼上。
- 只有修飾鍵的快捷鍵要在 1 秒內放開才算「按一下」。
- 「撤銷」只保留最近一次取消的錄音，而且只存在記憶體中。
- 簡轉繁只換字形，不換用語：例如「软件」會變成「軟件」而不是「軟體」。少數字會依 OpenCC 的詞典判斷，可能和預期不同（例如「头发干了」會變成「頭髮幹了」）。
- 尚未實作：翻譯模式、隨便問（對選取文字下指令）、字典自動學習、App 簽章與公證。

## 第三方資料

簡轉繁資料取自 [OpenCC](https://github.com/BYVoid/OpenCC) 的詞典，以 Apache License 2.0 授權，條款見 [third_party/OpenCC/LICENSE](third_party/OpenCC/LICENSE)。
