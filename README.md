<p align="center">
  <img src="docs/images/icon.png" width="112" height="112" alt="Voicecribe 圖示">
</p>

<h1 align="center">Voicecribe</h1>

<p align="center">按一下快捷鍵開始說話，再按一下，文字就出現在游標的位置。</p>

<p align="center">
  <a href="https://github.com/andy06andy06/Voicecribe/releases/latest"><img src="https://img.shields.io/github/v/release/andy06andy06/Voicecribe?label=%E4%B8%8B%E8%BC%89&style=flat-square" alt="下載"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20%E6%99%B6%E7%89%87-blue?style=flat-square" alt="macOS 14 以上">
  <img src="https://img.shields.io/badge/Windows-10%20%C2%B7%2011-blue?style=flat-square" alt="Windows 10、11">
</p>

![Voicecribe 主視窗](docs/images/home.png)

## 功能

- 🎙️ **任何 App 都能口述**：按一下開始、再按一下結束，文字直接輸入到游標位置。
- ✨ **自動整理**：刪掉語助詞和改口，補標點、分段、條列，簡體自動轉成繁體。
- 💬 **直接問**：選取一段文字，口述問題，回答顯示在浮動卡片上。
- 📚 **字典**：人名、公司名、專有名詞都照你的寫法。
- 🕘 **歷史紀錄與統計**：搜尋過去的口述和問答，看省下多少打字時間。
- 🔒 **資料留在你的電腦**：錄音不存檔，文字只存在本機；伺服器也可以換成自己架設的。

<p align="center">
  <img src="docs/images/pill.png" height="44" alt="口述中的浮動膠囊">
  &nbsp;&nbsp;
  <img src="docs/images/answer.png" width="440" alt="直接問的回答卡片">
</p>

## 安裝

到 [Releases](https://github.com/andy06andy06/Voicecribe/releases/latest) 下載：

| 平台 | 下載 | 需求 |
| --- | --- | --- |
| macOS | `Voicecribe-版本.dmg`，打開後把 Voicecribe 拖到「應用程式」 | macOS 14 以上、Apple 晶片 |
| Windows | `Voicecribe-版本-Setup.exe`，雙擊安裝 | Windows 10 22H2 或 11（64 位元） |

第一次打開時照引導畫面允許麥克風（Mac 還要允許「輔助使用」）。預設已經連到我們提供的伺服器，裝好就能用。

<details>
<summary>macOS：第一次打開時被擋下來</summary>

App 沒有經過 Apple 公證，第一次打開會顯示「無法打開」。允許一次之後就能直接打開。

- **macOS 15 以上**：看到警告後按「完成」，到 系統設定 › 隱私權與安全性，捲到最下面按「**強制打開**」，再按「打開」。
- **macOS 14**：在「應用程式」資料夾對 Voicecribe 按右鍵 › 打開，再按一次「打開」。

從 1.0.7 起，更新（包括自動更新）後不用再重新授權麥克風和「輔助使用」。從 1.0.6 以前的版本更新到 1.0.7 時還要再授權一次：到 系統設定 › 隱私權與安全性 › 輔助使用，把舊的 Voicecribe 移除（－）再重新授權。

</details>

<details>
<summary>Windows：出現「Windows 已保護您的電腦」</summary>

安裝程式沒有程式碼簽章。按「**其他資訊**」，再按「**仍要執行**」。

防毒軟體把 Voicecribe 當成可疑程式時：Voicecribe 會監聽口述快捷鍵、模擬貼上，這些動作和部分惡意程式相似，沒有簽章的程式比較容易被誤判。可以在防毒軟體裡把 Voicecribe 加入允許清單；用 Microsoft Defender 的話，也可以到 [Microsoft 的檔案提交網站](https://www.microsoft.com/en-us/wdsi/filesubmission) 回報誤判。

</details>

## 使用

| 動作 | macOS | Windows |
| --- | --- | --- |
| 開始／結束口述 | <kbd>Fn</kbd> | <kbd>Right Alt</kbd> |
| 直接問 | <kbd>Fn</kbd> + <kbd>Left Shift</kbd> | <kbd>Right Ctrl</kbd> + <kbd>Right Alt</kbd> |
| 取消 | <kbd>Esc</kbd> | <kbd>Esc</kbd> |

- 快捷鍵可以在 設定 › 一般 修改，也可以設定多組。
- 取消後約 4 秒內，按提示上的「撤銷」可以把剛才的錄音照樣轉成文字。
- **直接問**：選取文字（也可以不選）→ 按快捷鍵 → 說出問題 → 再按一次。回答可以整段複製，或選取一部分再複製。
- Mac 按 Fn 會跳出表情符號的話，到 系統設定 › 鍵盤，把「按下 🌐 鍵時」設為「不執行任何動作」。

<details>
<summary>改用自己架設的伺服器</summary>

Voicecribe 依序使用兩個 OpenAI 相容的模型：**① 語音轉文字**（Cohere Transcribe）→ **② 文字模型**（整理文字、回答直接問）。兩個都可以換成自己的伺服器，例如用 [vLLM](https://github.com/vllm-project/vllm)：

```bash
vllm serve CohereLabs/cohere-transcribe-03-2026 --served-model-name cohere --trust-remote-code
```

```bash
vllm serve Qwen/Qwen2.5-7B-Instruct --served-model-name qwen2.5-7b-instruct --port 8001
```

到 設定 › 服務，在對應的卡片填伺服器位址（例如 `http://<伺服器>:8000`），展開「進階設定」填模型名稱和 API Key，再按「測試連線」。整理方式和直接問的回答方式，可以在同一頁的 System Prompt 修改。

</details>

<details>
<summary>全部功能</summary>

| 功能 | 說明 |
| --- | --- |
| 浮動膠囊 | 口述時畫面底部顯示波形，不會搶走目前視窗的焦點 |
| 口述後潤飾 | 補標點、分段、條列；失敗或超過 15 秒時照樣插入原文 |
| 直接問 | 回答逐字顯示，卡片寬度依螢幕調整；可以整段或選取一部分複製 |
| 語音語言 | 自動偵測、繁體中文或 English |
| 簡體轉繁體 | 在 App 裡完成，不需要網路；可以關閉 |
| 插入文字 | 透過剪貼簿貼上，之後還原原本的剪貼簿內容 |
| 沒有輸入欄位時 | 不貼上，改顯示「複製最後的轉錄」 |
| 首頁統計 | 口述字數、節省的時間、平均速度、連續天數、活躍度熱力圖、各類 App 的比例 |
| 歷史紀錄 | 依日期分組，可篩選口述或問答、搜尋、複製、刪除，可設定保留期限 |
| 字典 | 潤飾時照字典裡的寫法整理 |
| 麥克風 | 自動偵測或指定一支，旁邊即時顯示音量 |
| 常駐 | Mac 在選單列，Windows 在系統匣（右鍵小視窗可開始口述、複製最後一筆） |
| 自動更新 | 有新版時自動下載，下載好後在主視窗右下角按「立即更新」安裝並重新開啟；自動下載可以在 設定 › 關於 關閉。Mac 版要放在「應用程式」資料夾 |
| 其他 | 外觀（系統、淺色、深色）、提示音、口述時靜音、單次口述上限、登入時啟動 |

</details>
