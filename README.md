<p align="center">
  <img src="src/Voicecribe.App/Assets/Voicecribe.png" width="128" height="128" alt="Voicecribe 圖示">
</p>

<h1 align="center">Voicecribe（Windows 版）</h1>

<p align="center">按一下快捷鍵開始說話，再按一下，文字就出現在游標的位置。</p>

---

Voicecribe 是 Windows 的語音輸入工具。在任何 App 裡，例如記事本、Chrome、LINE、Word，**按一下 Right Alt 開始說話，再按一下 Right Alt 結束**。Voicecribe 會把錄音送到你自己架設的語音轉文字伺服器，再把轉好的文字直接輸入到游標所在的位置。

- **任何 App 都能用**：只要游標所在的地方能打字，就能用說的。
- **繁體中文輸出**：伺服器回傳的簡體字會自動轉成繁體（台灣字形）。
- **資料留在你身邊**：錄音只會送到你在設定裡指定的伺服器，不會存檔。轉錄的文字只存在你的電腦上。
- **單一執行檔**：打包好的 `Voicecribe.exe` 已經內含執行環境，不需要另外安裝 .NET。
- **常駐系統匣**：關掉視窗後在右下角背景執行。

> macOS 版請見 [`main`](https://github.com/andy06andy06/Voicecribe/tree/main) branch。

## 目錄

- [系統需求](#系統需求)
- [安裝](#安裝)
- [第一次使用](#第一次使用)
- [連接語音轉文字伺服器](#連接語音轉文字伺服器)
- [使用方式](#使用方式)
- [功能一覽](#功能一覽)
- [隱私與資料](#隱私與資料)
- [更新到新版本](#更新到新版本)
- [解除安裝](#解除安裝)
- [常見問題](#常見問題)
- [已知限制](#已知限制)
- [授權](#授權)

## 系統需求

| 項目 | 需求 |
| --- | --- |
| Windows | **Windows 10 22H2 或 Windows 11**（64 位元） |
| 打包工具 | [Git](https://git-scm.com/download/win)、[.NET 11 SDK](https://dotnet.microsoft.com/download/dotnet/11.0)（只有打包時需要，執行 App 不需要） |
| 磁碟空間 | 執行檔約 65 MB |
| 語音轉文字伺服器 | 一台可以連線的 Cohere Transcribe 伺服器，詳見[連接語音轉文字伺服器](#連接語音轉文字伺服器) |
| 權限 | 麥克風（Windows 隱私設定裡要允許桌面應用程式使用麥克風） |

## 安裝

有兩種安裝方式：

- **[下載執行檔](#方法一下載執行檔)**：最簡單，不需要安裝任何開發工具。
- **[從原始碼打包](#方法二從原始碼打包)**：需要 Git 與 .NET 11 SDK。

### 方法一：下載執行檔

1. 到 [Releases](https://github.com/andy06andy06/Voicecribe/releases) 下載最新版的 `Voicecribe-版本-win-x64.exe`。
2. 照下面的[放到固定位置並執行](#4-放到固定位置並執行)放好並執行。建議把檔名改成 `Voicecribe.exe`，之後更新時直接覆蓋，「登入時自動啟動」才不會失效。
3. 第一次執行會出現 SmartScreen，見[第一次執行會出現 SmartScreen](#第一次執行會出現-smartscreen)。

### 方法二：從原始碼打包

整個過程只需要在 PowerShell 執行幾個指令，不需要會寫程式。

#### 1. 準備工具（只需要做一次）

安裝 [Git](https://git-scm.com/download/win) 和 [.NET 11 SDK](https://dotnet.microsoft.com/download/dotnet/11.0)。安裝完後，**重新開啟** PowerShell。

#### 2. 下載原始碼

```powershell
git clone -b claude/windows-wpf https://github.com/andy06andy06/Voicecribe.git $HOME\Developer\Voicecribe
```

```powershell
cd $HOME\Developer\Voicecribe
```

#### 3. 打包

```powershell
powershell -ExecutionPolicy Bypass -File scripts\publish.ps1
```

完成後會產生 `dist\Voicecribe.exe`。

#### 4. 放到固定位置並執行

1. 把 `Voicecribe.exe` 放到一個之後不會移動的資料夾，例如 `%LOCALAPPDATA%\Programs\Voicecribe\`。
   「登入時自動啟動」會記住 exe 的位置，之後再移動的話，自動啟動就會失效。
2. 雙擊 `Voicecribe.exe` 執行。想要的話，可以在 exe 上按右鍵 › 釘選到「開始」或工作列。

### 第一次執行會出現 SmartScreen

這個 exe 沒有程式碼簽章，Windows 會顯示「Windows 已保護您的電腦」：

1. 按 **其他資訊**。
2. 按 **仍要執行**。

之後就不會再出現。換成新版本的 exe 時，可能會再出現一次。

## 第一次使用

1. 啟動後會出現引導視窗，檢查麥克風。
   如果顯示被隱私設定擋住，按「開啟隱私設定」，把 **麥克風存取** 和 **讓桌面應用程式存取您的麥克風** 都打開。
2. 在「試試看」的輸入框裡按一下 **Right Alt**，說一句話，再按一下 **Right Alt**。
3. 之後 Voicecribe 會在系統匣（右下角，可能收在 ^ 裡面）背景執行。

App 預設使用 **Mock 模式**：只會插入一句範例文字，方便你先確認快捷鍵和輸入都正常。要真的辨識語音，請接著[連接語音轉文字伺服器](#連接語音轉文字伺服器)。

## 連接語音轉文字伺服器

Voicecribe 使用 **Cohere Transcribe** 語音模型，透過 [vLLM](https://github.com/vllm-project/vllm) 架成 OpenAI 相容的 API。

### 架設伺服器

在有 GPU 的電腦或伺服器上執行：

```bash
vllm serve CohereLabs/cohere-transcribe-03-2026 --served-model-name cohere --trust-remote-code
```

需要密碼保護的話，可以加上 `--api-key <自訂的金鑰>`。

### 在 Voicecribe 設定

打開設定（系統匣圖示按右鍵 › 設定…），到「服務」：

1. 關閉「使用 Mock 轉寫」。
2. **伺服器位址**：填 `http://<伺服器的 IP 或網址>:8000`。
3. **模型名稱**（在「進階設定」裡）：填 vLLM 的 `--served-model-name`，預設是 `cohere`。
4. **API Key**：伺服器有設定 `--api-key` 才需要填。
5. 按「**測試連線**」，確認伺服器有回應。

伺服器在公司內網、需要 VPN 才能連線的話，請先連上 VPN。

### 口述後潤飾（選用）

可以再接一個文字模型，轉寫完先整理文字（刪語助詞、補標點、條列），再插入。任何 OpenAI 相容的 chat API 都可以，例如用 vLLM 在另一個 port 架一個指令模型：

```bash
vllm serve Qwen/Qwen2.5-7B-Instruct --served-model-name qwen2.5-7b-instruct --port 8001
```

到 設定 › 服務：

1. 「文字模型」卡片：關閉「使用 Mock」，**伺服器位址**填 `http://<伺服器>:8001`，在「進階設定」填**模型名稱**，按「測試連線」。
2. 「潤飾」卡片：打開「口述後潤飾」。System Prompt 可以自己改，按「還原預設」回到預設內容。

潤飾失敗或超過 15 秒沒有回應時，會照樣插入轉寫原文，並提示「潤飾失敗，已插入原文」。

### 使用我們提供的伺服器

如果不想自己架設，想使用我們提供的伺服器，請聯絡我們，我們會提供伺服器位址與 API Key。

## 使用方式

| 動作 | 怎麼做 |
| --- | --- |
| 開始口述 | 按一下 **Right Alt**（或你設定的快捷鍵） |
| 結束並輸入文字 | 再按一下 **Right Alt**，或點膠囊上的 ✓ |
| 取消 | 口述或轉文字時按 **Esc**，或點膠囊上的 ✕ |
| 撤銷取消 | 取消後約 4 秒內，點提示上的「撤銷」，剛才的錄音會照樣轉成文字 |
| 沒有輸入欄位時 | 例如焦點在檔案總管的檔案清單上，Voicecribe 不會貼上，而是顯示「複製最後的轉錄」，點一下就能複製 |
| 拿回上一筆文字 | 系統匣圖示按右鍵 › 複製最後的轉錄，或到主視窗的「歷史紀錄」 |

口述時，螢幕底部中央會出現一個小膠囊，顯示 ✕、聲音波形和 ✓；轉文字時會顯示「Thinking」。這個膠囊不會搶走你正在用的視窗的焦點。

## 功能一覽

| 功能 | 說明 |
| --- | --- |
| 一鍵口述 | 按一下開始、再按一下結束，不用一直按著 |
| 自訂快捷鍵 | 可以設定多組，例如單按 Right Ctrl、Ctrl + Alt + D、F13 |
| 簡體轉繁體 | 自動把簡體字轉成繁體（台灣字形），在 App 裡完成、不需要網路；可以在設定裡關閉 |
| 插入文字 | 文字直接貼到游標位置，之後還原你原本剪貼簿裡的內容；暫存的文字不會進入 Win+V 剪貼簿歷程 |
| 首頁統計 | 口述字數、平均速度、節省的打字時間、連續使用天數、活躍度熱力圖、各類 App 的使用比例 |
| 歷史紀錄 | 所有轉錄文字依日期分組，可以搜尋、複製、刪除；可設定保留期限（永遠／1 年／30 天／7 天） |
| 字典 | 加入人名、公司名、專有名詞，並可選擇把它們提供給語音模型參考，提高辨識正確率（要看模型是否支援） |
| 外觀 | 跟隨系統、淺色、深色 |
| 其他設定 | 選擇麥克風、互動提示音、口述時把電腦靜音、單次口述上限、登入時自動啟動 |

## 隱私與資料

- **錄音**：只會送到你在「設定 › 服務」指定的語音轉文字伺服器，不會存在電腦上。Mock 模式不會送出任何資料。
- **潤飾**：開啟「口述後潤飾」時，轉寫出來的文字會送到你指定的文字模型伺服器。
- **轉錄文字、字典與設定**：只存在你的電腦，位置是 `%APPDATA%\Voicecribe`。API Key 也存在這裡的 `settings.json`。
- **剪貼簿**：輸入文字時會暫時借用剪貼簿，完成後還原成原本的內容（可以在設定裡關閉「貼上後還原剪貼簿」）。
- **錯誤紀錄**：存在 `%APPDATA%\Voicecribe\logs\voicecribe.log`，只在你的電腦上，不會自動送出。

## 更新到新版本

1. 系統匣圖示按右鍵 › **結束 Voicecribe**。
2. 取得新版的 exe：
   - **用下載執行檔安裝的**：到 [Releases](https://github.com/andy06andy06/Voicecribe/releases) 下載新版，改名成 `Voicecribe.exe`。
   - **從原始碼打包的**：下載新的原始碼並重新打包：

   ```powershell
   cd $HOME\Developer\Voicecribe
   ```

   ```powershell
   git pull
   ```

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\publish.ps1
   ```

3. 用新的 `Voicecribe.exe` 覆蓋原本放的那一個（位置要相同），再執行。

你的歷史紀錄、字典和設定都會保留。

## 解除安裝

1. 如果有開「登入時自動啟動」，先到 設定 › 一般 關掉。
2. 系統匣圖示按右鍵 › **結束 Voicecribe**。
3. 刪除 `Voicecribe.exe`，以及你放它的資料夾。
4. 想連資料一起刪除的話（歷史紀錄、字典、設定、錯誤紀錄），刪除 `%APPDATA%\Voicecribe` 資料夾。

## 常見問題

**按 Right Alt 沒有反應**
確認 Voicecribe 有在系統匣執行。如果你的鍵盤配置有 AltGr（例如德文、法文鍵盤），Right Alt 會被當成 AltGr，請到 設定 › 一般 › 口述快捷鍵 改成 Right Ctrl 或 F13。

**膠囊出現了，但沒有波形，或顯示「沒有辨識到任何文字」**
確認 Windows 設定 › 隱私權與安全性 › 麥克風 裡，「麥克風存取」和「讓桌面應用程式存取您的麥克風」都是開的，並在 Voicecribe 的 設定 › 一般 選對麥克風。

**轉出來的都是同一句範例文字**
這表示還在 Mock 模式。請到 設定 › 服務 關閉「使用 Mock（測試用）」，並填入伺服器。

**「測試連線」失敗**
確認伺服器位址和埠號（通常是 `:8000`）、伺服器有在執行、需要 VPN 的話已經連上，以及 API Key 和伺服器設定的一致。

**輸出還是簡體中文**
確認 設定 › 一般 裡的「轉成繁體中文」是開的，而且「語音語言」不是 English。

**文字沒有輸入到 App 裡**
以系統管理員身分執行的視窗（例如以管理員身分開的終端機）收不到 Voicecribe 送出的按鍵，Voicecribe 會改成複製到剪貼簿，請自己按 Ctrl+V。其他 App 也可以從系統匣圖示 › 複製最後的轉錄，再自己貼上。

**防毒軟體掃描很久或發出警告**
exe 沒有程式碼簽章，有些防毒軟體會比較謹慎。可以把 Voicecribe 所在的資料夾加入防毒軟體的例外清單。

**回報問題**
在 設定 › 關於 按「開啟紀錄檔」，把 `voicecribe.log` 附在回報裡。

## 已知限制

- 簡轉繁只換字形，不換用語。例如「软件」會變成「軟件」，不會變成「軟體」。少數字的轉換可能和預期不同，例如「头发干了」會變成「頭髮幹了」。
- 以系統管理員身分執行的視窗收不到 Voicecribe 送出的按鍵（Windows 的安全機制），只能改用複製貼上。
- 在有 AltGr 的鍵盤配置上，建議不要用 Right Alt 當快捷鍵。
- 單按 Alt 或 Win 當快捷鍵時，Voicecribe 會送出一個沒有作用的按鍵，避免放開時打開選單列或開始功能表。
- 少數 App（例如某些遊戲、遠端桌面視窗）可能攔截全域快捷鍵，或不接受 Ctrl+V。
- 瀏覽器裡焦點不在輸入框時，Voicecribe 通常判斷不出來，會照樣嘗試貼上。
- exe 沒有程式碼簽章，第一次執行會出現 SmartScreen。

## 授權

Voicecribe 以 [MIT License](LICENSE) 授權。

簡轉繁資料取自 [OpenCC](https://github.com/BYVoid/OpenCC) 的詞典，以 Apache License 2.0 授權，條款見 [third_party/OpenCC/LICENSE](third_party/OpenCC/LICENSE)。

開發者相關的資訊（編譯、測試清單、專案結構、API 細節）請見 [DEVELOPMENT.md](DEVELOPMENT.md)。
