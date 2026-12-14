<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png" width="128" height="128" alt="Voicecribe 圖示">
</p>

<h1 align="center">Voicecribe</h1>

<p align="center">按一下快捷鍵開始說話，再按一下，文字就出現在游標的位置。</p>

---

Voicecribe 是 macOS 的語音輸入工具。在任何 App 裡，例如備忘錄、Slack、瀏覽器、Word，**按一下 Fn 開始說話，再按一下 Fn 結束**。Voicecribe 會把錄音送到你自己架設的語音轉文字伺服器，再把轉好的文字直接輸入到游標所在的位置。

- **任何 App 都能用**：只要游標所在的地方能打字，就能用說的。
- **繁體中文輸出**：伺服器回傳的簡體字會自動轉成繁體（台灣字形）。
- **資料留在你身邊**：錄音只會送到你在設定裡指定的伺服器，不會存檔。轉錄的文字只存在你的 Mac 上。
- **常駐選單列**：平常不佔用 Dock，需要時才打開主視窗。

> Windows 版請見 [`claude/windows-wpf`](https://github.com/andy06andy06/Voicecribe/tree/claude/windows-wpf) branch。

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
| macOS | **macOS 14 Sonoma 以上** |
| Mac | Apple 晶片（M 系列）。不支援 Intel Mac |
| Xcode | 從原始碼打包才需要：**Xcode 15 以上**（要安裝，但平常不用打開） |
| 其他工具 | 從原始碼打包才需要：[Homebrew](https://brew.sh/)、XcodeGen |
| Apple ID | 從原始碼打包時建議準備一個（免費的就可以），用來固定 App 的簽章 |
| 語音轉文字伺服器 | 一台可以連線的 Cohere Transcribe 伺服器，詳見[連接語音轉文字伺服器](#連接語音轉文字伺服器) |
| 權限 | 麥克風、輔助使用 |

## 安裝

有兩種安裝方式：

- **[下載安裝檔](#方法一下載安裝檔)**：最簡單，不需要安裝任何開發工具。
- **[從原始碼打包](#方法二從原始碼打包)**：需要 Xcode。好處是更新時不用重新授權「輔助使用」。

### 方法一：下載安裝檔

1. 到 [Releases](https://github.com/andy06andy06/Voicecribe/releases) 下載最新版的 `Voicecribe-版本.dmg`。
2. 打開 DMG，把 **Voicecribe** 拖到旁邊的「**應用程式**」資料夾。
3. 打開「應用程式」資料夾裡的 Voicecribe。**第一次打開時 macOS 會擋下來**，請照下面的步驟允許。

#### 第一次打開時被 macOS 擋下來

Voicecribe 沒有付費加入 Apple 開發者計畫，所以沒有經過 Apple 公證。第一次打開時，macOS 會顯示「無法打開」或「無法驗證開發者」，這是正常的。允許一次之後，之後就能直接打開。

**macOS 15 Sequoia 以上**

1. 打開 Voicecribe，看到警告後按「完成」（不要按「移到垃圾桶」）。
2. 打開 系統設定 › 隱私權與安全性，捲到最下面的「安全性」。
3. 會看到「已阻擋 Voicecribe」的訊息，按旁邊的「**強制打開**」（英文介面是 Open Anyway）。
4. 再按一次「打開」，輸入 Mac 的密碼。

**macOS 14 Sonoma**

1. 在「應用程式」資料夾裡，按住 Control 鍵點一下 Voicecribe（或按右鍵），選「打開」。
2. 在跳出的視窗再按一次「打開」。

如果上面的按鈕沒有出現，也可以在「終端機」執行下面的指令，再打開 Voicecribe：

```bash
xattr -dr com.apple.quarantine /Applications/Voicecribe.app
```

打開之後，接著看[第一次使用](#第一次使用)。

### 方法二：從原始碼打包

整個過程只需要在「終端機」執行幾個指令，不需要會寫程式，也不需要打開 Xcode 來編譯。

#### 1. 準備工具（只需要做一次）

1. 從 App Store 安裝 **Xcode**。安裝完**打開一次**，同意授權條款並等它裝完元件，之後就可以關掉。
2. 安裝 [Homebrew](https://brew.sh/)（已經有的話可以跳過）。
3. 打開「終端機」，安裝 XcodeGen：

   ```bash
   brew install xcodegen
   ```

#### 2. 下載原始碼

```bash
git clone https://github.com/andy06andy06/Voicecribe.git ~/Developer/Voicecribe
```

```bash
cd ~/Developer/Voicecribe
```

> 建議放在 `~/Developer` 這類**沒有 iCloud 同步**的資料夾。放在有同步的「桌面」或「文件」也能用，但比較容易遇到簽章問題。

#### 3. 固定簽章（建議，只需要做一次）

macOS 會依 App 的簽章記住你給過的「輔助使用」權限。沒有固定簽章的話，**每次更新 App 都要重新授權一次**。

1. 打開 Xcode › Settings… › Accounts，登入 Apple ID（免費帳號也可以）。
2. 選取帳號 › Manage Certificates… › 左下角 ＋ › **Apple Development**，然後關掉 Xcode。
3. 在終端機執行：

   ```bash
   ./scripts/setup-signing.sh
   ```

   腳本會自動找出你的 Team ID。如果你有多個 Team，腳本會列出來，再照提示指定其中一個，例如 `./scripts/setup-signing.sh ABCDE12345`。

#### 4. 打包並安裝

```bash
./scripts/build-app.sh
```

第一次打包需要幾分鐘。完成後，`Voicecribe.app` 會裝到「應用程式」資料夾並自動開啟。之後可以從 Launchpad、Spotlight 或「應用程式」資料夾直接打開。

## 第一次使用

App 開啟後會出現引導畫面，照著做就可以：

1. **麥克風**：允許 Voicecribe 使用麥克風。
2. **輔助使用**：到 系統設定 › 隱私權與安全性 › 輔助使用，打開 Voicecribe。全域快捷鍵、把文字輸入到其他 App 都需要這個權限。
3. **🌐／Fn 鍵**：到 系統設定 › 鍵盤，把「按下 🌐 鍵時」設為「**不執行任何動作**」，避免按 Fn 時跳出表情符號或切換輸入法。
   不想用 Fn 的話，也可以到 設定 › 一般 › 快捷鍵 改成別的按鍵。
4. 在引導畫面的輸入框試一次口述。

App 預設使用 **Mock 模式**：只會插入一句範例文字，方便你先確認快捷鍵和輸入都正常。要真的辨識語音，請接著[連接語音轉文字伺服器](#連接語音轉文字伺服器)。

完成後，Voicecribe 會常駐在畫面上方的**選單列**。要回到主視窗，點選單列的 Voicecribe 圖示 › 開啟 Voicecribe…；設定在主視窗左下角的齒輪。

## 連接語音轉文字伺服器

Voicecribe 使用 **Cohere Transcribe** 語音模型，透過 [vLLM](https://github.com/vllm-project/vllm) 架成 OpenAI 相容的 API。

### 架設伺服器

在有 GPU 的電腦或伺服器上執行：

```bash
vllm serve CohereLabs/cohere-transcribe-03-2026 --served-model-name cohere --trust-remote-code
```

需要密碼保護的話，可以加上 `--api-key <自訂的金鑰>`。

### 在 Voicecribe 設定

到 設定 › 服務：

1. 關閉「使用 Mock 轉寫」。
2. **伺服器位址**：填 `http://<伺服器的 IP 或網址>:8000`。
3. **模型名稱**（在「進階設定」裡）：填 vLLM 的 `--served-model-name`，預設是 `cohere`。
4. **API Key**（在「進階設定」裡）：伺服器有設定 `--api-key` 才需要填。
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
| 開始口述 | 按一下 **Fn**（或你設定的快捷鍵） |
| 結束並輸入文字 | 再按一下 **Fn**，或點膠囊上的 ✓ |
| 取消 | 口述或轉文字時按 **Esc**，或點膠囊上的 ✕ |
| 撤銷取消 | 取消後約 4 秒內，點提示上的「撤銷」，剛才的錄音會照樣轉成文字 |
| 沒有輸入欄位時 | 例如焦點在檔案清單上，Voicecribe 不會貼上，而是顯示「複製最後的轉錄」，點一下就能複製 |
| 拿回上一筆文字 | 選單列圖示 › 複製最近一次結果，或到主視窗的「歷史紀錄」 |

口述時，畫面底部中央會出現一個小膠囊，顯示 ✕、聲音波形和 ✓；轉文字時會顯示「Thinking」。這個膠囊不會搶走你正在用的視窗的焦點。

## 功能一覽

| 功能 | 說明 |
| --- | --- |
| 一鍵口述 | 按一下開始、再按一下結束，不用一直按著 |
| 自訂快捷鍵 | 可以設定多組：只用修飾鍵（Fn、Right Option、Fn + Left Shift）、修飾鍵加一般鍵（⌃⌥D），或單獨使用 F1–F20 |
| 簡體轉繁體 | 自動把簡體字轉成繁體（台灣字形），在 App 裡完成、不需要網路；可以在設定裡關閉 |
| 插入文字 | 文字直接輸入到游標位置，之後還原你原本剪貼簿裡的內容 |
| 首頁統計 | 口述字數、節省的打字時間、平均口述速度、活躍天數熱力圖、各類 App 的使用比例 |
| 歷史紀錄 | 所有轉錄文字依日期分組，可以搜尋、複製、刪除；可設定保留期限（永遠／1 年／30 天／7 天） |
| 字典 | 加入人名、公司名、專有名詞，並可選擇把它們提供給語音模型參考，提高辨識正確率（要看模型是否支援） |
| 外觀 | 跟隨系統、淺色、深色 |
| 其他設定 | 選擇麥克風、互動提示音、口述時把系統音量靜音、單次錄音上限、登入時啟動、在 Dock 中顯示 |

## 隱私與資料

- **錄音**：只會送到你在「設定 › 服務」指定的語音轉文字伺服器，不會存在 Mac 上。Mock 模式不會送出任何資料。
- **潤飾**：開啟「口述後潤飾」時，轉寫出來的文字會送到你指定的文字模型伺服器。
- **轉錄文字、字典與設定**：只存在你的 Mac，位置是 `~/Library/Application Support/Voicecribe/`。
- **剪貼簿**：輸入文字時會暫時借用剪貼簿，完成後還原成原本的內容（可以在設定裡關閉「還原剪貼簿」）。
- **權限用途**：麥克風用來錄音。輔助使用用來偵測快捷鍵、把文字輸入到其他 App，以及判斷游標是否在輸入欄位。

## 更新到新版本

你的歷史紀錄、字典和設定在更新後都會保留。

### 用下載安裝檔安裝的

1. 結束 Voicecribe（選單列圖示 › 結束 Voicecribe）。
2. 到 [Releases](https://github.com/andy06andy06/Voicecribe/releases) 下載新版的 DMG，把 Voicecribe 拖到「應用程式」資料夾，選「取代」。
3. 第一次打開新版時，macOS 會再擋一次，照[第一次打開時被 macOS 擋下來](#第一次打開時被-macos-擋下來)的步驟允許。
4. **重新授權「輔助使用」**：到 系統設定 › 隱私權與安全性 › 輔助使用，選取舊的 Voicecribe 按「－」移除，再重新打開 Voicecribe 並授權一次。
   下載版的簽章每一版都不同，macOS 會把新版當成另一個 App，所以每次更新都要做這一步。

### 從原始碼打包的

```bash
cd ~/Developer/Voicecribe
```

```bash
git pull
```

```bash
./scripts/build-app.sh
```

腳本會結束正在執行的 Voicecribe、安裝新版本，再重新開啟。

## 解除安裝

1. 如果有開「登入時啟動」，先到 設定 › 一般 關掉。
2. 結束 Voicecribe（選單列圖示 › 結束 Voicecribe），然後刪除 App：

   ```bash
   rm -rf /Applications/Voicecribe.app
   ```

3. 想連資料一起刪除的話（歷史紀錄、字典、設定）：

   ```bash
   rm -rf ~/Library/Application\ Support/Voicecribe ~/Library/Caches/Voicecribe
   ```

4. 清除系統裡的權限紀錄：

   ```bash
   tccutil reset Accessibility com.voicecribe.app
   ```

   ```bash
   tccutil reset Microphone com.voicecribe.app
   ```

## 常見問題

**按 Fn 會跳出表情符號，或切換輸入法**
到 系統設定 › 鍵盤，把「按下 🌐 鍵時」設為「不執行任何動作」。或者到 設定 › 一般 › 快捷鍵，改用其他按鍵。

**按快捷鍵沒有反應**
確認 系統設定 › 隱私權與安全性 › 輔助使用 裡的 Voicecribe 是開的。如果已經開著還是沒反應，先把它移除（選取後按 －），再重新開啟 Voicecribe，重新授權一次。

**打開時出現「無法打開」或「無法驗證開發者」**
下載的安裝檔沒有經過 Apple 公證，第一次打開時會被擋下來。照[第一次打開時被 macOS 擋下來](#第一次打開時被-macos-擋下來)的步驟允許一次即可。

**每次更新後都要重新授權「輔助使用」**
用下載安裝檔安裝的話，這是正常的，請照[更新到新版本](#用下載安裝檔安裝的)的步驟 4 重新授權。
從原始碼打包的話，這是因為還沒固定簽章。請做一次[方法二的步驟 3](#3-固定簽章建議只需要做一次)，然後重新打包。

**轉出來的都是同一句範例文字**
這表示還在 Mock 模式。請到 設定 › 服務 關閉「使用 Mock 轉寫」，並填入伺服器。

**「測試連線」失敗**
確認伺服器位址和埠號（通常是 `:8000`）、伺服器有在執行、需要 VPN 的話已經連上，以及 API Key 和伺服器設定的一致。

**輸出還是簡體中文**
確認 設定 › 一般 › 語言 裡的「轉成繁體中文」是開的，而且「語音語言」不是 English。

**文字沒有輸入到 App 裡**
少數 App 不接受貼上，或判斷不出游標位置。這時可以用畫面上出現的「複製最後的轉錄」，或從選單列圖示 › 複製最近一次結果，再自己貼上。

**打包時出現「resource fork, Finder information, or similar detritus not allowed」**
專案放在有 iCloud 同步的資料夾時可能發生。把專案搬到 `~/Developer` 這類沒有同步的資料夾，再執行一次 `./scripts/build-app.sh`。

**換了新版本，但 Finder 或 Dock 還顯示舊圖示**
這是系統的圖示快取還沒更新。登出再登入，或在終端機執行 `killall Dock Finder`。

## 已知限制

- 簡轉繁只換字形，不換用語。例如「软件」會變成「軟件」，不會變成「軟體」。少數字的轉換可能和預期不同，例如「头发干了」會變成「頭髮幹了」。
- 使用 Dvorak 等非 QWERTY 鍵盤配置時，輸入文字可能失敗。
- 部分 Electron 或自繪介面的 App 拿不到游標資訊，Voicecribe 會照樣嘗試貼上。
- 只用修飾鍵的快捷鍵（例如 Fn）要在 1 秒內放開，才算「按一下」。
- 「撤銷」只保留最近一次取消的錄音，而且 App 結束後就會消失。
- App 沒有經過 Apple 公證：下載的安裝檔第一次打開時會被 macOS 擋下來，每次更新後也要重新授權「輔助使用」。

## 授權

Voicecribe 以 [MIT License](LICENSE) 授權。

簡轉繁資料取自 [OpenCC](https://github.com/BYVoid/OpenCC) 的詞典，以 Apache License 2.0 授權，條款見 [third_party/OpenCC/LICENSE](third_party/OpenCC/LICENSE)。

開發者相關的資訊（在 Xcode 裡執行、專案結構、單元測試、API 細節）請見 [DEVELOPMENT.md](DEVELOPMENT.md)。
