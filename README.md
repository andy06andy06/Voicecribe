# Voicecribe（Windows 版）

按一下快捷鍵開始說話，再按一下，文字就會出現在游標的位置。

> 這個 branch（`claude/windows-wpf`）只放 Windows 版。macOS 版在 `main`。
> 兩個版本的產品、服務和模型都一樣，只是執行環境不同。

- 支援 Windows 10 22H2 與 Windows 11（64 位元）
- C# .NET 11 + WPF
- 語音轉文字：自己架設的 **Cohere Transcribe**（vLLM，OpenAI 相容 API），預設先用 Mock
- App 本身不做 AI 潤飾，需要的話請在伺服器端處理

## 功能

- **口述**：預設快捷鍵是 **Right Alt**，按一下開始、再按一下結束；口述時按 **Esc** 取消，取消後 4 秒內可以「撤銷」
- **浮動膠囊**：螢幕底部顯示 ✕／波形／✓，轉文字時顯示 Thinking；不會搶走目前視窗的焦點
- **插入文字**：透過剪貼簿 + Ctrl+V 貼到游標位置，之後還原原本的剪貼簿（暫存的文字不會進入 Win+V 剪貼簿歷程）
- **簡體轉繁體**：轉錄結果的簡體字自動轉成繁體（台灣字形），規則和 [OpenCC](https://github.com/BYVoid/OpenCC) 的 `s2tw` 相同，內建在 App 裡，不需要 Python 或網路；可以在設定裡關閉，語音語言設為 English 時不轉換
- **找不到輸入欄位時**：用 UI Automation 判斷焦點，確定不在輸入欄位（例如檔案總管的檔案清單）時，改顯示「複製最後的轉錄」卡片；判斷不出來時照樣貼上
- **自訂快捷鍵**：可以設定多組，例如單按 Right Ctrl、Ctrl + Alt + D、F13
- **首頁**：總字數、平均速度、節省時間、連續使用天數、活躍度熱力圖、使用情境圓餅圖
- **歷史紀錄**：只存文字（不存錄音），可搜尋、複製、刪除、設定保留期限
- **字典**：人名、術語；可選擇當作 prompt 送給語音轉文字服務
- **設定**：麥克風、語音語言、轉成繁體中文、互動聲音、語音輸入時靜音、單次口述上限、外觀（系統／淺色／深色）、登入時自動啟動、還原剪貼簿、打字速度、伺服器設定與測試連線
- **系統匣**：關閉視窗後繼續在右下角執行；右鍵可以開始口述、複製最後的轉錄、結束
- 介面為繁體中文；資料存在 `%APPDATA%\Voicecribe`（`settings.json`、`history.json`、`dictionary.json`）

## 下載與執行

### 方法一：從 GitHub Actions 下載（不用安裝任何東西）

1. 打開 repo 的 **Actions** 頁面，選 **Windows build**，點最新一次成功（綠色勾勾）的執行。
2. 在頁面下方 **Artifacts** 下載 `Voicecribe-win-x64`，解壓縮後得到 `Voicecribe.exe`。
3. 把 `Voicecribe.exe` 放到固定的位置（例如 `C:\Users\你的名字\Apps\Voicecribe\`），再雙擊執行。

### 方法二：自己編譯

需要 [.NET 11 SDK](https://dotnet.microsoft.com/download/dotnet/11.0)。

```powershell
git clone https://github.com/andy06andy06/Voicecribe.git
cd Voicecribe
git checkout claude/windows-wpf
powershell -ExecutionPolicy Bypass -File scripts\publish.ps1
```

完成後會產生 `dist\Voicecribe.exe`（約 65 MB，內含 .NET，不需要另外安裝）。

在 macOS／Linux 上也可以交叉編譯：`./scripts/publish.sh`。

### 第一次執行會出現 SmartScreen

這個 exe 沒有程式碼簽章，Windows 會顯示「Windows 已保護您的電腦」。

1. 按 **其他資訊**
2. 按 **仍要執行**

之後就不會再出現（換成新版本的 exe 時可能會再出現一次）。

## 第一次使用

1. 啟動後會出現引導視窗，檢查麥克風。
   - 如果顯示被隱私設定擋住：按「開啟麥克風隱私設定」，開啟 **麥克風存取** 以及 **讓桌面應用程式存取您的麥克風**。
2. 在「試試看」的輸入框裡按一下 **Right Alt**，說一句話，再按一下 **Right Alt**。
   - 預設是 **Mock**：會插入一句範例文字，不會真的辨識。
3. 之後 Voicecribe 會在系統匣（右下角，可能收在 ^ 裡面）執行。

## 在 Windows 上測試的清單

先用 Mock 測：

1. **記事本**：按一下 Right Alt → 底部出現膠囊與波形 → 說話 → 再按一下 Right Alt → Thinking → 插入一句範例文字。
2. **Esc 取消**：口述中按 Esc → 出現「轉錄已取消［撤銷］」→ 4 秒內按「撤銷」→ 照樣轉文字並插入。
3. **✕ 與 ✓**：用滑鼠按膠囊上的 ✕（取消）與 ✓（完成），目前的視窗不應該失去焦點。
4. **沒有輸入欄位**：點一下桌面或檔案總管的檔案清單，再口述 → 出現「複製最後的轉錄」卡片，按下去後可以 Ctrl+V 貼上。
5. **各種 App**：Chrome／Edge 的輸入框、LINE 或 Slack、VS Code、Word，各試一次。
6. **剪貼簿**：先複製一段文字，口述完後按 Ctrl+V，應該還是原本複製的文字（「貼上後還原剪貼簿」開啟時）。
7. **Right Alt 不會打開選單**：在記事本按一下 Right Alt 開始、再按一下結束，記事本的選單列不應該被選取。
8. **自訂快捷鍵**：設定 → 一般 → 新增快捷鍵，例如 Ctrl + Alt + D 或單按 Right Ctrl，試試看新的快捷鍵。
9. **首頁、歷史紀錄、字典、設定**：數字與圖表會更新；可以搜尋、複製、刪除；外觀切換淺色／深色。
10. **系統匣**：關閉主視窗後，右下角圖示的右鍵選單可以開始口述、複製最後的轉錄、結束。
11. **登入時自動啟動**：開啟後登出再登入，Voicecribe 會在系統匣出現（不會跳出主視窗）。
12. **語音輸入時靜音**：開啟後播放音樂再口述，口述時應該靜音，結束後恢復。

伺服器準備好後，關閉 Mock，在「設定 → 服務」按「測試連線」，再實際口述中文與英文各一次。

有問題時請附上 `%APPDATA%\Voicecribe\logs\voicecribe.log`。

## 連接 Cohere Transcribe

在 **設定 → 服務**：

1. 關閉「使用 Mock」
2. **伺服器位址**：例如 `http://192.168.1.20:8000`（App 會呼叫 `/v1/audio/transcriptions`；網址已經包含 `/v1` 或完整路徑也可以）
3. **模型**：預設 `CohereLabs/cohere-transcribe-03-2026`
4. **API Key**：伺服器有設定才需要（以 `Authorization: Bearer` 送出）
5. 按 **測試連線**（會送 1 秒靜音）

送出的請求：`POST {伺服器}/v1/audio/transcriptions`，multipart 欄位 `file`（16 kHz 單聲道 WAV）、`model`、`response_format=json`，以及選填的 `language`（`zh`／`en`）和 `prompt`（字典詞彙）。

伺服器需要 VPN 才能連時，請先連上 VPN。

## 已知限制

- **以系統管理員身分執行的視窗**（例如以管理員身分開的終端機）收不到一般程式送出的按鍵（Windows 的 UIPI 機制）。這時 Voicecribe 會改成把文字複製到剪貼簿，請自己按 Ctrl+V。
- **Right Alt 與 AltGr**：在有 AltGr 的鍵盤配置（例如德文、法文）上，Right Alt 是用來輸入特殊字元的 AltGr，建議到設定把快捷鍵換成別的（例如 Right Ctrl 或 F13）。
- 單按 Alt 或 Win 當快捷鍵時，Voicecribe 會送出一個沒有作用的按鍵，避免放開時打開選單列或開始功能表。
- 少數 App（例如某些遊戲、遠端桌面視窗）可能攔截全域快捷鍵，或不接受 Ctrl+V。
- 判斷焦點是否在輸入欄位用的是 UI Automation；瀏覽器裡焦點不在輸入框時通常判斷不出來，會照樣嘗試貼上。
- **簡轉繁只換字形，不換用語**：例如「软件」會變成「軟件」而不是「軟體」。少數字會依 OpenCC 的詞典判斷，可能和預期不同（例如「头发干了」會變成「頭髮幹了」）。
- exe 沒有簽章，防毒軟體可能會掃描比較久或誤判。

## 專案結構

```
Voicecribe.sln
src/Voicecribe.Core/          不依賴 Windows 的核心邏輯（net11.0）
  Models/  Hotkeys/  Audio/  Stt/  Stats/  Context/  Store/
  Text/    簡轉繁（s2tw.txt 由 scripts/opencc/build_s2tw.py 從 OpenCC 詞典產生）
src/Voicecribe.App/           WPF App（net11.0-windows）
  Hotkeys/   全域鍵盤 hook、快捷鍵名稱
  Audio/     WASAPI 錄音、裝置、靜音、提示音
  Insert/    剪貼簿貼上、UI Automation 焦點判斷
  Overlay/   浮動膠囊與提示卡片
  Views/     主視窗、首頁、歷史紀錄、字典、設定、引導
  Theme/     淺色／深色主題與控制項樣式
  Platform/  系統匣、開機啟動、紀錄檔、自我檢查
tests/Voicecribe.Core.Tests/  xUnit
scripts/                      發佈腳本；opencc/ 是產生簡轉繁資料的工具
third_party/OpenCC/           OpenCC 的授權條款
.github/workflows/windows.yml 在 Windows 上編譯、測試、產生 exe
```

## 開發

```powershell
dotnet test tests/Voicecribe.Core.Tests        # 核心測試（Windows／macOS／Linux 都可以跑）
dotnet run --project src/Voicecribe.App         # 執行 App（Windows）
```

更新簡轉繁資料（需要 Python 與網路）：

```bash
pip install opencc==1.4.2
python3 scripts/opencc/build_s2tw.py src/Voicecribe.Core/Text/s2tw.txt tests/Voicecribe.Core.Tests/Data/s2tw-golden.tsv
```

腳本會用 30,000 組隨機字串確認轉換結果和 OpenCC 一致，並重新產生測試用的對照資料。

自我檢查：`Voicecribe.exe --smoke-test <資料夾>` 會建立所有視窗、切換淺色／深色，把畫面存成 PNG，並寫出 `report.txt`（CI 會跑）。

錯誤紀錄：`%APPDATA%\Voicecribe\logs\voicecribe.log`（設定 → 關於 → 開啟紀錄檔）。

## 授權

見 [LICENSE](LICENSE)。

簡轉繁資料取自 [OpenCC](https://github.com/BYVoid/OpenCC) 的詞典，以 Apache License 2.0 授權，條款見 [third_party/OpenCC/LICENSE](third_party/OpenCC/LICENSE)。
