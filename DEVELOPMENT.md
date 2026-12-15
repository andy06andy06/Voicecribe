# Voicecribe 開發說明（Windows）

給要修改 Voicecribe 程式碼的開發者。一般安裝與使用方式請見 [README.md](README.md)。

> 這個 branch（`claude/windows-wpf`）只放 Windows 版，不會合併回 `main`。macOS 版在 `main`。兩個版本的產品、服務和模型都一樣，只是執行環境不同。

## 開發環境

- C# .NET 11 + WPF（`global.json` 指定 .NET 11 SDK）
- 執行 App 需要 Windows；核心邏輯（`Voicecribe.Core`）與測試在 Windows、macOS、Linux 都可以跑
- 套件只用 NAudio（MIT）

```powershell
dotnet test tests/Voicecribe.Core.Tests        # 核心測試（Windows／macOS／Linux 都可以跑）
dotnet run --project src/Voicecribe.App         # 執行 App（Windows）
```

## 打包

```powershell
powershell -ExecutionPolicy Bypass -File scripts\publish.ps1
```

產生 `dist\Voicecribe.exe`（win-x64、self-contained 單一檔案，約 65 MB，內含 .NET）。

安裝程式用 [Inno Setup 6](https://jrsoftware.org/isdl.php) 從這個 exe 產生，腳本在 `installer/Voicecribe.iss`：

```powershell
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" /DAppVersion=0.2.0 installer\Voicecribe.iss
```

產生 `dist\Voicecribe-0.2.0-Setup.exe`。安裝到 `%LOCALAPPDATA%\Programs\Voicecribe`（不需要系統管理員權限），在 HKCU 寫入解除安裝資訊；`AppId` 固定不變，升級時才會覆蓋同一份安裝。GitHub Actions 每次建置都會產生安裝程式，並做一次靜默安裝、啟動、解除安裝的測試。

在 macOS 或 Linux 上也可以交叉編譯：

```bash
./scripts/publish.sh
```

## GitHub Actions

`.github/workflows/windows.yml` 會在 `windows-latest` 上：

1. 還原套件、執行測試
2. 打包 `Voicecribe.exe`
3. 執行自我檢查（見下方），並把截圖輸出到記錄裡
4. 產生安裝程式，並做一次靜默安裝、啟動、解除安裝的測試
5. 把安裝程式附加到 GitHub Release（push 到這個 branch 或手動執行時）
6. 上傳 `Voicecribe-win-x64`（單一 exe）和 `Voicecribe-Setup`（安裝程式）artifact

有 repo 存取權限的人，可以到 **Actions › Windows build** 最新一次成功的執行，從 **Artifacts** 下載 exe 或安裝程式。

### 發佈到 GitHub Release

版本號在 `Directory.Build.props` 的 `<Version>`。push 到 `claude/windows-wpf` 時，如果已經有 `v<Version>` 這個 Release，而且裡面還沒有 `Voicecribe-<Version>-Setup.exe`，就會自動附加上去（Release 只放安裝程式，不放單一 exe）；Release 不存在或檔案已經在，就略過，不會覆蓋。

Mac 和 Windows 共用同一個 Release。發佈新版的順序：

1. 兩邊都把版本號改成新版本（Windows：`Directory.Build.props`；Mac：`main` 的 `project.yml`）。
2. 在 Mac 上打包 DMG，建立 Release `v<版本>` 並附上 DMG。
3. push `claude/windows-wpf`（或在 Release 建立後再 push 一次），安裝程式會自動附加。

## 自我檢查

```powershell
Voicecribe.exe --smoke-test <資料夾>
```

會建立所有視窗、切換淺色／深色，把畫面存成 PNG，並寫出 `report.txt`。CI 會執行這個檢查。

## 在 Windows 上手動測試的清單

先在「設定 → 服務」按兩個「測試連線」，確認都顯示「✅ 已連線」：

1. **記事本**：按一下 Right Alt → 底部出現膠囊與波形 → 說話 → 再按一下 Right Alt → Thinking → 插入轉寫結果。
2. **Esc 取消**：口述中按 Esc → 出現「轉錄已取消［撤銷］」→ 4 秒內按「撤銷」→ 照樣轉文字並插入。
3. **✕ 與 ✓**：用滑鼠按膠囊上的 ✕（取消）與 ✓（完成），目前的視窗不應該失去焦點。
4. **沒有輸入欄位**：點一下桌面或檔案總管的檔案清單，再口述 → 出現「複製最後的轉錄」卡片，按下去後可以 Ctrl+V 貼上。
5. **各種 App**：Chrome／Edge 的輸入框、LINE 或 Slack、VS Code、Word，各試一次。
6. **剪貼簿**：先複製一段文字，口述完後按 Ctrl+V，應該還是原本複製的文字（「貼上後還原剪貼簿」開啟時）。
7. **Right Alt 不會打開選單**：在記事本按一下 Right Alt 開始、再按一下結束，記事本的選單列不應該被選取。
8. **自訂快捷鍵**：設定 → 一般 → 再加一個，例如 Ctrl + Alt + D 或單按 Right Ctrl，試試看新的快捷鍵；按一下已有的快捷鍵框可以重新錄製、取代那一組。
9. **首頁、歷史紀錄、字典、設定**：數字與圖表會更新；可以搜尋、複製、刪除；外觀切換淺色／深色。
10. **系統匣**：關閉主視窗後，右下角圖示的右鍵選單可以開始口述、複製最後的轉錄、結束。
11. **登入時自動啟動**：開啟後登出再登入，Voicecribe 會在系統匣出現（不會跳出主視窗）。
12. **語音輸入時靜音**：開啟後播放音樂再口述，口述時應該靜音，結束後恢復。
13. **簡轉繁**：伺服器回傳簡體時，插入的是繁體；關閉「轉成繁體中文」或語言設為 English 時不轉換。

最後實際口述中文與英文各一次；字典裡加一個專有名詞，開啟潤飾後口述，確認插入的是字典裡的寫法。

## 簡轉繁資料

`src/Voicecribe.Core/Text/s2tw.txt` 由 OpenCC 1.4.2 的 `s2tw` 詞典產生，轉換規則寫在 `ChineseConverter.cs`。要更新時（需要 Python 與網路）：

```bash
pip install opencc==1.4.2
python3 scripts/opencc/build_s2tw.py src/Voicecribe.Core/Text/s2tw.txt tests/Voicecribe.Core.Tests/Data/s2tw-golden.tsv
```

腳本會用 30,000 組隨機字串確認轉換結果和 OpenCC 一致，並重新產生測試用的對照資料。macOS 版使用同一份資料與同一支腳本。

## 語音轉文字 API

Voicecribe 呼叫 OpenAI 相容的 `POST {伺服器}/v1/audio/transcriptions`（伺服器位址已經包含 `/v1` 或完整路徑也可以）。

送出的 multipart 欄位：

| 欄位 | 內容 |
| --- | --- |
| `file` | 16 kHz 單聲道 WAV |
| `model` | 設定裡的模型名稱 |
| `response_format` | `json` |
| `language` | 自動偵測時不送；繁體中文送 `zh`；English 送 `en` |
| `transcript_mode` | 固定送 `clean`，請伺服器回傳整理過的逐字稿 |

有 API Key 時以 `Authorization: Bearer <key>` 送出。回應讀取 `{"text": "..."}`。字典詞彙不送給語音轉文字模型，只在潤飾時（「② 文字模型 › 進階設定 › 送出字典詞彙」開啟時）加進文字模型的 system prompt。

## 專案結構

```
Voicecribe.sln
design/AppIcon.svg            App 圖示的原始向量檔
src/Voicecribe.Core/          不依賴 Windows 的核心邏輯（net11.0）
  Models/  Hotkeys/  Audio/  Stt/  Stats/  Context/  Store/
  Text/    簡轉繁（ChineseConverter、s2tw.txt）
src/Voicecribe.App/           WPF App（net11.0-windows10.0.19041.0）
  Assets/    App 圖示（.ico、.png）
  Hotkeys/   全域鍵盤 hook、快捷鍵名稱
  Audio/     WASAPI 錄音、裝置、靜音、提示音
  Insert/    剪貼簿貼上、UI Automation 焦點判斷
  Overlay/   浮動膠囊與提示卡片
  Views/     主視窗、首頁、歷史紀錄、字典、設定、引導
  Theme/     淺色／深色主題、控制項樣式、動畫
  Platform/  系統匣、開機啟動、紀錄檔、自我檢查
tests/Voicecribe.Core.Tests/  xUnit
scripts/                      發佈腳本；opencc/ 是產生簡轉繁資料的工具
third_party/OpenCC/           OpenCC 的授權條款
.github/workflows/windows.yml 在 Windows 上編譯、測試、產生 exe
```

資料存在 `%APPDATA%\Voicecribe`（`settings.json`、`history.json`、`dictionary.json`、`logs\voicecribe.log`）。開機啟動寫在 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`。

## 技術上的限制

- 以系統管理員身分執行的視窗收不到一般程式送出的按鍵（UIPI），這時改成複製到剪貼簿。
- 有 AltGr 的鍵盤配置會把 Right Alt 當成 AltGr。
- 單按 Alt 或 Win 當快捷鍵時，會送出一個沒有作用的按鍵，避免放開時打開選單列或開始功能表。
- 判斷焦點是否在輸入欄位用的是 UI Automation；瀏覽器裡焦點不在輸入框時通常判斷不出來，會照樣嘗試貼上。
