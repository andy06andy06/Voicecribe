<p align="center">
  <img src="src/Voicecribe.App/Assets/Voicecribe.png" width="128" height="128" alt="Voicecribe 圖示">
</p>

<h1 align="center">Voicecribe（Windows 版）</h1>

<p align="center">按一下快捷鍵開始說話，再按一下，文字就出現在游標的位置。</p>

---

Voicecribe 是 Windows 的語音輸入工具。在任何 App 裡，例如記事本、Chrome、LINE、Word，**按一下 Right Alt 開始說話，再按一下 Right Alt 結束**。Voicecribe 會把錄音送到語音轉文字伺服器，再把轉好的文字直接輸入到游標所在的位置。也可以再交給文字模型整理一次（刪語助詞、補標點）再輸入。

- **任何 App 都能用**：只要游標所在的地方能打字，就能用說的。
- **繁體中文輸出**：伺服器回傳的簡體字會自動轉成繁體（台灣字形）。
- **開箱即用**：預設已經填好我們提供的伺服器，裝好就能口述；也可以改用自己架設的伺服器。
- **資料留在你身邊**：錄音只會送到設定裡指定的伺服器，不會存檔。轉錄的文字只存在你的電腦上。
- **單一執行檔**：打包好的 `Voicecribe.exe` 已經內含執行環境，不需要另外安裝 .NET。
- **常駐系統匣**：關掉視窗後在右下角背景執行。

> macOS 版請見 [`main`](https://github.com/andy06andy06/Voicecribe/tree/main) branch。

## 目錄

- [系統需求](#系統需求)
- [安裝](#安裝)
- [第一次使用](#第一次使用)
- [伺服器設定](#伺服器設定)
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
| 伺服器 | 預設使用我們提供的伺服器，需要能連上網路；也可以自己架設，詳見[伺服器設定](#伺服器設定) |
| 權限 | 麥克風（Windows 隱私設定裡要允許桌面應用程式使用麥克風） |

## 安裝

有三種安裝方式：

- **[安裝程式](#方法一安裝程式建議)**（建議）：跟一般應用程式一樣安裝，可以從 Windows 設定解除安裝。
- **[單一執行檔](#方法二單一執行檔)**：不安裝，自己找地方放 exe。
- **[從原始碼打包](#方法三從原始碼打包)**：需要 Git 與 .NET 11 SDK。

### 方法一：安裝程式（建議）

1. 到 [Releases](https://github.com/andy06andy06/Voicecribe/releases) 下載最新版的 `Voicecribe-版本-Setup.exe`。
2. 雙擊執行。第一次會出現 SmartScreen，見[第一次執行會出現 SmartScreen](#第一次執行會出現-smartscreen)。
3. 照畫面安裝。可以勾選「建立桌面捷徑」；最後勾「啟動 Voicecribe」就會直接開啟。

安裝程式的行為：

- 裝在目前使用者的資料夾（`%LOCALAPPDATA%\Programs\Voicecribe`），**不需要系統管理員權限**。
- 會出現在 Windows 設定 › 應用程式 › 已安裝的應用程式，可以從那裡解除安裝。
- 安裝或更新時，如果 Voicecribe 正在執行，會先自動把它關掉。

### 方法二：單一執行檔

1. 到 [Releases](https://github.com/andy06andy06/Voicecribe/releases) 下載最新版的 `Voicecribe-版本-win-x64.exe`。
2. 照下面的[放到固定位置並執行](#4-放到固定位置並執行)放好並執行。建議把檔名改成 `Voicecribe.exe`，之後更新時直接覆蓋，「登入時自動啟動」才不會失效。
3. 第一次執行會出現 SmartScreen，見[第一次執行會出現 SmartScreen](#第一次執行會出現-smartscreen)。

### 方法三：從原始碼打包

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

1. 把 `Voicecribe.exe` 放到一個之後不會移動的資料夾，例如 `%USERPROFILE%\Apps\Voicecribe\`（不要放在安裝程式用的 `%LOCALAPPDATA%\Programs\Voicecribe`）。
   「登入時自動啟動」會記住 exe 的位置，之後再移動的話，自動啟動就會失效。
2. 雙擊 `Voicecribe.exe` 執行。想要的話，可以在 exe 上按右鍵 › 釘選到「開始」或工作列。

想要自己做安裝程式的話，另外安裝 [Inno Setup 6](https://jrsoftware.org/isdl.php)，在打包完之後執行（版本號換成 `Directory.Build.props` 裡的 `Version`）：

```powershell
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" /DAppVersion=0.2.0 installer\Voicecribe.iss
```

完成後會產生 `dist\Voicecribe-0.2.0-Setup.exe`。

### 第一次執行會出現 SmartScreen

安裝程式和 exe 都沒有程式碼簽章，Windows 會顯示「Windows 已保護您的電腦」：

1. 按 **其他資訊**。
2. 按 **仍要執行**。

之後就不會再出現。換成新版本的 exe 時，可能會再出現一次。

## 第一次使用

1. 啟動後會出現引導視窗，檢查麥克風。
   如果顯示被隱私設定擋住，按「開啟隱私設定」，把 **麥克風存取** 和 **讓桌面應用程式存取您的麥克風** 都打開。
2. 在「試試看」的輸入框裡按一下 **Right Alt**，說一句話，再按一下 **Right Alt**。
3. 之後 Voicecribe 會在系統匣（右下角，可能收在 ^ 裡面）背景執行。

App 預設已經連到我們提供的語音轉文字伺服器，裝好就能直接口述。要改用自己的伺服器，或打開口述後潤飾，請見[伺服器設定](#伺服器設定)。

## 伺服器設定

Voicecribe 用兩個模型，依序處理你的口述。打開設定（系統匣圖示按右鍵 › 設定…），到「服務」，最上面的流程圖會顯示目前的狀態：

**錄音 → ① 語音轉文字模型 → ② 文字模型 → 插入文字**

| 模型 | 做什麼 | 預設 |
| --- | --- | --- |
| ① 語音轉文字模型 | 把錄音轉成文字（Cohere Transcribe） | 開啟，連到我們提供的伺服器 |
| ② 文字模型 | 口述後潤飾：刪語助詞、補標點、條列整理 | 關閉。關閉時流程圖上會顯示「略過 · 潤飾已關閉」 |

兩個模型都是 OpenAI 相容的 API，可以分別換成自己架設的伺服器。

### 使用我們提供的伺服器

預設的伺服器位址已經填好，不用設定。如果需要 API Key，或想確認伺服器位址，請聯絡我們。

### 改用自己架設的語音轉文字伺服器

在有 GPU 的電腦或伺服器上，用 [vLLM](https://github.com/vllm-project/vllm) 架設 Cohere Transcribe：

```bash
vllm serve CohereLabs/cohere-transcribe-03-2026 --served-model-name cohere --trust-remote-code
```

需要密碼保護的話，可以加上 `--api-key <自訂的金鑰>`。

接著在「① 語音轉文字模型」卡片：

1. **伺服器位址**：填 `http://<伺服器的 IP 或網址>:8000`。
2. 展開「**進階設定**」：
   - **模型名稱**：填 vLLM 的 `--served-model-name`，預設是 `cohere`。
   - **API Key**：伺服器有設定 `--api-key` 才需要填。
   - **送出字典詞彙**：把字典裡的詞提供給模型參考（要看模型是否支援）。
3. 按「**測試連線**」，確認伺服器有回應。

伺服器在公司內網、需要 VPN 才能連線的話，請先連上 VPN。

### 口述後潤飾（選用）

在「② 文字模型」卡片最上面打開「**口述後潤飾**」。開啟後，轉寫出來的文字會先交給文字模型整理，再插入。預設連到我們提供的文字模型。

想改用自己的文字模型，任何 OpenAI 相容的 chat API 都可以，例如用 vLLM 在另一個 port 架一個指令模型：

```bash
vllm serve Qwen/Qwen2.5-7B-Instruct --served-model-name qwen2.5-7b-instruct --port 8001
```

然後在「② 文字模型」卡片：

1. **伺服器位址**：填 `http://<伺服器>:8001`。
2. 展開「**進階設定**」，**模型名稱**填 vLLM 的 `--served-model-name`，需要的話填 **API Key**。
3. 按「**測試連線**」。

要調整整理的方式，展開「**潤飾指示（System Prompt）**」修改；按「還原預設」可以回到預設內容。收合時，這一列右邊會顯示目前是「預設」還是「已自訂」。

潤飾失敗或超過 15 秒沒有回應時，會照樣插入轉寫原文，並提示「潤飾失敗，已插入原文」。

### Mock 模式（測試用）

兩張卡片的「進階設定」裡各有一個 **Mock** 開關（預設關閉）。打開後不會連線，語音轉文字只會插入一句範例文字、潤飾只會在文字前面加上「（Mock 潤飾）」，適合伺服器還沒架好時，先確認快捷鍵和輸入流程正常。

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
| 口述後潤飾 | 轉寫完交給文字模型刪語助詞、補標點、條列整理再插入；整理方式可以自訂，失敗時照樣插入原文 |
| 簡體轉繁體 | 自動把簡體字轉成繁體（台灣字形），在 App 裡完成、不需要網路；可以在設定裡關閉 |
| 插入文字 | 文字直接貼到游標位置，之後還原你原本剪貼簿裡的內容；暫存的文字不會進入 Win+V 剪貼簿歷程 |
| 首頁統計 | 口述字數、平均速度、節省的打字時間、連續使用天數、活躍度熱力圖、各類 App 的使用比例 |
| 歷史紀錄 | 所有轉錄文字依日期分組，可以搜尋、複製、刪除；可設定保留期限（永遠／1 年／30 天／7 天） |
| 字典 | 加入人名、公司名、專有名詞，並可選擇把它們提供給語音模型參考，提高辨識正確率（要看模型是否支援） |
| 外觀 | 跟隨系統、淺色、深色 |
| 選擇麥克風 | 在 設定 › 一般 點「麥克風」，可以選「自動偵測」（跟著系統預設）或任一支實體麥克風；選中的那一支旁邊會即時顯示音量，方便確認有收到聲音 |
| 其他設定 | 互動提示音、口述時把電腦靜音、單次口述上限、登入時自動啟動 |

## 隱私與資料

- **錄音**：只會送到「設定 › 服務」裡的語音轉文字伺服器（預設是我們提供的伺服器），不會存在電腦上。Mock 模式不會送出任何資料。
- **潤飾**：只有開啟「口述後潤飾」時，轉寫出來的文字才會送到文字模型伺服器（預設是我們提供的伺服器）。
- **轉錄文字、字典與設定**：只存在你的電腦，位置是 `%APPDATA%\Voicecribe`。API Key 也存在這裡的 `settings.json`。
- **剪貼簿**：輸入文字時會暫時借用剪貼簿，完成後還原成原本的內容（可以在設定裡關閉「貼上後還原剪貼簿」）。
- **錯誤紀錄**：存在 `%APPDATA%\Voicecribe\logs\voicecribe.log`，只在你的電腦上，不會自動送出。

## 更新到新版本

你的歷史紀錄、字典和設定都會保留。

### 用安裝程式安裝的

下載新版的 `Voicecribe-版本-Setup.exe`，直接執行就會覆蓋舊版。正在執行的 Voicecribe 會自動關掉，安裝完勾「啟動 Voicecribe」重新開啟。

### 用單一執行檔或從原始碼打包的

1. 系統匣圖示按右鍵 › **結束 Voicecribe**。
2. 取得新版的 exe：
   - **下載執行檔的**：到 [Releases](https://github.com/andy06andy06/Voicecribe/releases) 下載新版，改名成 `Voicecribe.exe`。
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

想從單一執行檔改用安裝程式：先結束 Voicecribe、刪掉原本的 exe，再執行安裝程式。設定會保留；「登入時自動啟動」在新版第一次啟動時會自動改指向安裝的位置。

## 解除安裝

### 用安裝程式安裝的

到 Windows 設定 › 應用程式 › 已安裝的應用程式，找到 **Voicecribe** › 解除安裝。正在執行的 Voicecribe 會自動關掉，「登入時自動啟動」和桌面捷徑也會一起移除。

### 用單一執行檔的

1. 如果有開「登入時自動啟動」，先到 設定 › 一般 關掉。
2. 系統匣圖示按右鍵 › **結束 Voicecribe**。
3. 刪除 `Voicecribe.exe`，以及你放它的資料夾。

### 刪除資料

兩種方式解除安裝都不會刪除你的資料。想連資料一起刪除的話（歷史紀錄、字典、設定、錯誤紀錄），刪除 `%APPDATA%\Voicecribe` 資料夾。

## 常見問題

**按 Right Alt 沒有反應**
確認 Voicecribe 有在系統匣執行。如果你的鍵盤配置有 AltGr（例如德文、法文鍵盤），Right Alt 會被當成 AltGr，請到 設定 › 一般 › 口述快捷鍵 改成 Right Ctrl 或 F13。

**膠囊出現了，但沒有波形，或顯示「沒有辨識到任何文字」**
確認 Windows 設定 › 隱私權與安全性 › 麥克風 裡，「麥克風存取」和「讓桌面應用程式存取您的麥克風」都是開的，並到 Voicecribe 的 設定 › 一般 › 麥克風 選一支說話時音量條會跳動的麥克風。

**轉出來的都是同一句範例文字**
這表示「① 語音轉文字模型」的 Mock 開著。請到 設定 › 服務 › ① 語音轉文字模型 › 進階設定，關閉「使用 Mock 轉寫」。

**「測試連線」失敗**
用預設伺服器的話，先確認網路正常；需要 VPN 的話請先連上。自己架設的話，確認伺服器位址和埠號（語音轉文字通常是 `:8000`）、伺服器有在執行，以及 API Key 和伺服器設定的一致。

**潤飾後的文字和原文一樣，或出現「潤飾失敗，已插入原文」**
確認 設定 › 服務 › ② 文字模型 的「口述後潤飾」是開的，並按「測試連線」。文字模型超過 15 秒沒有回應也會改插入原文。

**麥克風選單裡的音量條沒有跳動**
確認 Windows 的麥克風隱私設定有開（見上一題），然後換一支麥克風試試。

**麥克風選單裡找不到某支麥克風**
選單只列出實體麥克風，會議軟體或混音軟體建立的虛擬裝置不會顯示（Windows 版是依裝置名稱判斷，例如 VB-Audio、Voicemeeter、Zoom Audio）。已經選用的裝置不受影響，會照樣列出。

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
- 麥克風選單用裝置名稱判斷虛擬裝置，少數虛擬裝置可能還是會出現在清單裡。

## 授權

Voicecribe 以 [MIT License](LICENSE) 授權。

簡轉繁資料取自 [OpenCC](https://github.com/BYVoid/OpenCC) 的詞典，以 Apache License 2.0 授權，條款見 [third_party/OpenCC/LICENSE](third_party/OpenCC/LICENSE)。

開發者相關的資訊（編譯、測試清單、專案結構、API 細節）請見 [DEVELOPMENT.md](DEVELOPMENT.md)。
