using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Voicecribe.App.Controls;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Insert;
using Voicecribe.Core.Hotkeys;
using Voicecribe.App.Overlay;
using Voicecribe.App.Theme;
using Voicecribe.App.Views;
using Voicecribe.Core.Llm;
using Voicecribe.Core.Models;
using Voicecribe.Core.Stt;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Platform;

/// <summary>
/// <c>Voicecribe.exe --smoke-test &lt;資料夾&gt;</c>：建立所有視窗、切換每個頁面與主題，並把畫面存成 PNG。
/// 給 CI 檢查 XAML 與資源在執行時沒有錯誤。不會安裝鍵盤 hook，也不會用到麥克風。
/// </summary>
public static class SmokeTest
{
    public static int Run(string outputDirectory)
    {
        var report = new List<string>();
        int failures = 0;
        // 截圖要的是最後的畫面：動畫直接跳到結果
        Motion.Instant = true;
        // 一般截圖不受今天日期影響；聖誕裝飾另外截
        Festive.Override = false;
        Directory.CreateDirectory(outputDirectory);
        string reportPath = Path.Combine(outputDirectory, "report.txt");
        _reportPath = reportPath;
        File.WriteAllText(reportPath, "");

        // 看門狗：某一步卡住超過 60 秒就寫下是哪一步，然後結束
        string currentStep = "啟動";
        var lastProgress = DateTime.UtcNow;
        var watchdog = new Thread(() =>
        {
            while (true)
            {
                Thread.Sleep(1000);
                if (DateTime.UtcNow - lastProgress > TimeSpan.FromSeconds(60))
                {
                    File.AppendAllText(reportPath, $"TIMEOUT {currentStep}{Environment.NewLine}");
                    Environment.Exit(3);
                }
            }
        })
        { IsBackground = true };
        watchdog.Start();

        void Step(string name, Action action)
        {
            currentStep = name;
            lastProgress = DateTime.UtcNow;
            File.AppendAllText(reportPath, $"...  {name}{Environment.NewLine}");
            string line;
            try
            {
                action();
                line = "OK   " + name;
            }
            catch (Exception ex)
            {
                failures++;
                line = "FAIL " + name + Environment.NewLine + ex;
            }
            report.Add(line);
            File.AppendAllText(reportPath, line + Environment.NewLine);
            lastProgress = DateTime.UtcNow;
        }

        string dataDirectory = Path.Combine(Path.GetTempPath(), "voicecribe-smoke-data-" + Guid.NewGuid().ToString("N"));
        AppServices? services = null;
        try
        {
            Step("AppState 與範例資料", () =>
            {
                var state = new AppState(dataDirectory);
                Seed(state);
                // CI 連不到真的伺服器：換成假的模型（App 裡沒有這個開關）
                AppCoordinator.SttProviderOverride = _ => new MockSttProvider();
                AppCoordinator.LlmProviderOverride = _ => new MockLlmProvider();
                ThemeManager.Initialize(AppearanceMode.Light);
                var overlay = new OverlayWindow();
                var hook = new KeyboardHook(state.Settings.DictationHotkeys);
                services = new AppServices(state, hook, overlay, new AppCoordinator(state, hook, overlay));
                services.Updater = new AutoUpdater(services);
            });
            if (services is null) return Finish(reportPath, failures + 1);
            var s = services;

            foreach (var mode in new[] { AppearanceMode.Light, AppearanceMode.Dark })
            {
                string suffix = mode == AppearanceMode.Dark ? "dark" : "light";
                Step($"主題 {suffix}", () => ThemeManager.Apply(mode));
                foreach (var page in new[] { "home", "history", "dictionary" })
                {
                    Step($"主視窗 {page} ({suffix})", () =>
                    {
                        Trace("main window");
                        var main = s.Main;
                        Trace("main window created");
                        main.ShowPage(page);
                        Trace("page " + page);
                        Capture(s.Main, Path.Combine(outputDirectory, $"main-{page}-{suffix}.png"));
                        if (page == "home")
                        {
                            s.Main.Splash.ShowForTesting();
                            Capture(s.Main, Path.Combine(outputDirectory, $"launch-splash-{suffix}.png"));
                            s.Main.Splash.HideForTesting();
                            if (s.Main.PageHost.Content is HomeView home)
                            {
                                Festive.Override = true;
                                home.RefreshForTesting();
                                Capture(s.Main, Path.Combine(outputDirectory, $"main-home-christmas-{suffix}.png"));
                                s.Main.Splash.ShowForTesting();
                                Capture(s.Main, Path.Combine(outputDirectory, $"launch-splash-christmas-{suffix}.png"));
                                s.Main.Splash.HideForTesting();
                                Festive.Override = false;
                                home.RefreshForTesting();
                            }
                            if (s.Updater is { } updater)
                            {
                                updater.SetForTesting(UpdatePhase.Ready, new Version(1, 0, 10));
                                Capture(s.Main, Path.Combine(outputDirectory, $"main-home-update-ready-{suffix}.png"));
                                updater.SetForTesting(UpdatePhase.Installing, new Version(1, 0, 10));
                                Capture(s.Main, Path.Combine(outputDirectory, $"main-home-update-installing-{suffix}.png"));
                                updater.SetForTesting(UpdatePhase.NotInstalled, null);
                            }
                        }
                        if (page == "history" && s.Main.PageHost.Content is HistoryView history)
                        {
                            history.ShowKind(HistoryKind.Ask);
                            Capture(s.Main, Path.Combine(outputDirectory, $"main-history-ask-{suffix}.png"));
                            history.ShowKind(null);
                        }
                    });
                }
                // 幾個中間寬度：確認每個切換點前後都不會跑版（只拍淺色，深色排版一樣）
                if (mode == AppearanceMode.Light)
                {
                    foreach (int width in new[] { 820, 900, 1000, 1300 })
                    {
                        foreach (var page in new[] { "home", "history", "dictionary" })
                        {
                            Step($"主視窗寬 {width} {page}", () =>
                            {
                                s.Main.ShowPage(page);
                                Capture(s.Main, Path.Combine(outputDirectory, $"main-{page}-w{width}.png"),
                                    at: new Size(width, 720));
                            });
                        }
                    }
                }
                // 最小視窗大小：確認窄版排版（統計卡兩欄、圖表上下排列）不會跑版
                foreach (var page in new[] { "home", "history", "dictionary" })
                {
                    Step($"主視窗最小尺寸 {page} ({suffix})", () =>
                    {
                        s.Main.ShowPage(page);
                        Capture(s.Main, Path.Combine(outputDirectory, $"main-{page}-narrow-{suffix}.png"),
                            at: new Size(s.Main.MinWidth, s.Main.MinHeight));
                    });
                }
                Step($"設定最小尺寸 ({suffix})", () =>
                {
                    var window = new SettingsWindow(s);
                    window.ShowTab("general");
                    Capture(window, Path.Combine(outputDirectory, $"settings-general-narrow-{suffix}.png"),
                        at: new Size(window.MinWidth, window.MinHeight));
                    window.ShowTab("service");
                    Capture(window, Path.Combine(outputDirectory, $"settings-service-narrow-{suffix}.png"),
                        at: new Size(window.MinWidth, window.MinHeight));
                    window.Close();
                });
                foreach (var tab in new[] { "general", "service", "about" })
                {
                    Step($"設定 {tab} ({suffix})", () =>
                    {
                        var window = new SettingsWindow(s);
                        Trace("settings created");
                        window.ShowTab(tab);
                        Capture(window, Path.Combine(outputDirectory, $"settings-{tab}-{suffix}.png"));
                        if (tab == "about" && s.Updater is { } updater)
                        {
                            updater.SetForTesting(UpdatePhase.Ready, new Version(1, 0, 1));
                            Capture(window, Path.Combine(outputDirectory, $"settings-about-update-ready-{suffix}.png"));
                            updater.SetForTesting(UpdatePhase.Downloading, new Version(1, 0, 1));
                            Capture(window, Path.Combine(outputDirectory, $"settings-about-update-downloading-{suffix}.png"));
                            updater.SetForTesting(UpdatePhase.NotInstalled, null);
                        }
                        if (tab == "general")
                        {
                            window.ScrollToEnd();
                            Capture(window, Path.Combine(outputDirectory, $"settings-general-bottom-{suffix}.png"));
                        }
                        if (tab == "service")
                        {
                            window.ExpandAdvanced();
                            Capture(window, Path.Combine(outputDirectory, $"settings-service-advanced-{suffix}.png"));
                            window.ScrollToEnd();
                            Capture(window, Path.Combine(outputDirectory, $"settings-service-bottom-{suffix}.png"));
                            // 展開潤飾指示
                            window.ExpandPolishPrompt();
                            window.ScrollToEnd();
                            Capture(window, Path.Combine(outputDirectory, $"settings-service-prompt-{suffix}.png"));
                            window.ExpandAskPrompt();
                            window.ScrollToEnd();
                            Capture(window, Path.Combine(outputDirectory, $"settings-service-askprompt-{suffix}.png"));
                        }
                        window.Close();
                    });
                }
                Step($"模型清單 ({suffix})", () =>
                {
                    var stt = new ModelPickerPanel("cohere", ModelKind.Transcription);
                    stt.ShowList(new ModelList(["cohere", "gpt-4o-transcribe", "whisper-large-v3", "whisper-large-v3-turbo"], true));
                    CapturePanel(stt, Path.Combine(outputDirectory, $"model-picker-{suffix}.png"));
                    var chat = new ModelPickerPanel("qwen4", ModelKind.Chat);
                    chat.ShowList(new ModelList(["claude-sonnet", "gemma-3-27b", "gpt-4o-mini", "qwen4", "qwen4-mini", "my-qwen-test"], false));
                    chat.SearchBox.Text = "qwen";
                    CapturePanel(chat, Path.Combine(outputDirectory, $"model-picker-search-{suffix}.png"));
                    var failed = new ModelPickerPanel("cohere", ModelKind.Transcription);
                    failed.ShowError("請先填伺服器位址。");
                    CapturePanel(failed, Path.Combine(outputDirectory, $"model-picker-error-{suffix}.png"));
                });
                Step($"麥克風選單 ({suffix})", () =>
                {
                    var picker = new MicrophonePickerWindow(s.State, null);
                    var content = (FrameworkElement)picker.Content;
                    content.Measure(new Size(picker.Width, double.PositiveInfinity));
                    Capture(picker, Path.Combine(outputDirectory, $"microphone-picker-{suffix}.png"),
                        at: new Size(picker.Width, Math.Ceiling(content.DesiredSize.Height)));
                    picker.Close();
                });
                Step($"引導 ({suffix})", () =>
                {
                    var window = new OnboardingWindow(s);
                    Capture(window, Path.Combine(outputDirectory, $"onboarding-{suffix}.png"));
                    window.Close();
                });
            }

            // 分享圖片：不管目前主題，一律是深色
            foreach (var mode in new[] { AppearanceMode.Light, AppearanceMode.Dark })
            {
                Step($"分享圖片（App 為 {mode}）", () =>
                {
                    ThemeManager.Apply(mode);
                    var image = ShareImage.Render(s);
                    ShareImage.SavePng(image, Path.Combine(outputDirectory, $"share-image-from-{mode.ToString().ToLowerInvariant()}.png"));
                    Trace($"share image {image.PixelWidth}x{image.PixelHeight}");
                });
            }
            Step("浮動膠囊：口述中", () =>
            {
                s.Overlay.ShowListening();
                for (int i = 0; i < 13; i++)
                {
                    s.Overlay.SetLevel((float)(0.3 + 0.6 * Math.Abs(Math.Sin(i))));
                    Pump(TimeSpan.FromMilliseconds(40));
                }
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-listening.png"), show: false);
            });
            Step("浮動膠囊：Thinking", () =>
            {
                s.Overlay.ShowThinking();
                Pump(TimeSpan.FromMilliseconds(300));
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-thinking.png"), show: false);
                s.Overlay.SetThinkingStage(ThinkingStage.Polishing);
                Pump(TimeSpan.FromMilliseconds(300));
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-polishing.png"), show: false);
            });
            Step("浮動膠囊：直接問", () =>
            {
                s.Overlay.ShowListening(asking: true, selection: "The meeting has been moved to 4 PM.");
                for (int i = 0; i < 13; i++)
                {
                    s.Overlay.SetLevel((float)(0.3 + 0.6 * Math.Abs(Math.Sin(i))));
                    Pump(TimeSpan.FromMilliseconds(40));
                }
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-asking.png"), show: false);
                s.Overlay.ShowThinking();
                Pump(TimeSpan.FromMilliseconds(300));
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-asking-thinking.png"), show: false);
            });
            Step("直接問：換內容時視窗不移動", () =>
            {
                s.Overlay.ShowListening(asking: true, selection: "選取的文字");
                Pump(TimeSpan.FromMilliseconds(200));
                var hwnd = new WindowInteropHelper(s.Overlay).Handle;
                GetWindowRect(hwnd, out var start);
                void Check(string state)
                {
                    Pump(TimeSpan.FromMilliseconds(200));
                    GetWindowRect(hwnd, out var now);
                    Trace($"{state}: {now.Left},{now.Top} {now.Width}x{now.Height}");
                    if (!now.Equals(start)) throw new InvalidOperationException($"{state}：視窗從 {start.Left},{start.Top} {start.Width}x{start.Height} 變成 {now.Left},{now.Top} {now.Width}x{now.Height}");
                }
                s.Overlay.ShowThinking();
                Check("Thinking");
                s.Overlay.SetThinkingStage(ThinkingStage.Polishing);
                Check("整理中");
                s.Overlay.ShowAnswer("這段在說什麼？");
                Check("思考中");
                s.Overlay.UpdateAnswer(string.Join("\n", Enumerable.Range(1, 30).Select(i => $"第 {i} 行")), streaming: true);
                Check("回答");
            });
            Step("回答卡片", () =>
            {
                s.Overlay.ShowAnswer("這段在說什麼？幫我用一句話說明。");
                Pump(TimeSpan.FromMilliseconds(300));
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-answer-thinking.png"), show: false);
                s.Overlay.UpdateAnswer("會議改到**下午四點**，地點不變。\n- 記得帶", streaming: true);
                Pump(TimeSpan.FromMilliseconds(200));
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-answer-streaming.png"), show: false);
                var longAnswer = string.Join("\n", Enumerable.Range(1, 30).Select(i => $"- 第 {i} 點：這是一段比較長的回答內容，用來確認卡片會限制高度並且可以捲動。"));
                s.Overlay.UpdateAnswer(longAnswer, streaming: false);
                Pump(TimeSpan.FromMilliseconds(200));
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-answer-long.png"), show: false);
                s.Overlay.SelectAnswerForTesting(4, 12);
                Pump(TimeSpan.FromMilliseconds(100));
                if (s.Overlay.SelectedAnswerText.Length == 0) throw new InvalidOperationException("回答區選取不到文字");
                Trace("selected answer: " + s.Overlay.SelectedAnswerText);
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-answer-selected.png"), show: false);
                if (OverlayWindow.AnswerWidthFor(1280) != 576 || OverlayWindow.AnswerWidthFor(800) != OverlayWindow.MinAnswerWidth
                    || OverlayWindow.AnswerWidthFor(3840) != OverlayWindow.MaxAnswerWidth)
                    throw new InvalidOperationException("回答卡片寬度計算不對");
                s.Overlay.ShowAnswerError("無法連線到文字模型伺服器：No such host is known.");
                Pump(TimeSpan.FromMilliseconds(200));
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-answer-error.png"), show: false);
                s.Overlay.HideOverlay();
                Pump(TimeSpan.FromMilliseconds(400));
            });
            Step("提示卡片：已取消", () =>
            {
                s.Overlay.ShowToast(ToastKind.Cancelled, "轉錄已取消", "撤銷", () => { });
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-cancelled.png"), show: false);
            });
            Step("提示卡片：複製", () =>
            {
                s.Overlay.ShowToast(ToastKind.Copy, "沒有偵測到輸入欄位。", "複製最後的轉錄", () => { });
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-copy.png"), show: false);
            });
            Step("提示卡片：錯誤", () =>
            {
                s.Overlay.ShowToast(ToastKind.Error, "無法連線到語音轉文字伺服器，請確認位址與網路（VPN）。", "重試", () => { });
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-error.png"), show: false);
                s.Overlay.HideOverlay();
            });
            Step("對話框", () =>
            {
                // 只建立、不顯示（ShowDialog 會卡住）
                var box = new TextBox { Tag = "placeholder" };
                box.Measure(new Size(200, 40));
            });
            // 最後才真的顯示視窗：確認 Show 與訊息迴圈正常（CI 的工作階段不一定有桌面，卡住會由看門狗回報）
            Step("顯示主視窗", () =>
            {
                Trace("show");
                s.Main.Show();
                Trace("shown");
                Pump(TimeSpan.FromMilliseconds(500));
                Trace("pumped");
                s.Main.Hide();
            });
            Step("顯示浮動膠囊", () =>
            {
                s.Overlay.ShowListening();
                Trace("overlay shown");
                Pump(TimeSpan.FromMilliseconds(300));
                s.Overlay.HideOverlay();
                Trace("overlay hidden");
            });
            Step("鍵盤 hook 安裝與移除", () =>
            {
                var hook = new KeyboardHook([HotkeyCombo.RightAlt]);
                hook.Install();
                Trace("hook installed: " + hook.IsInstalled);
                hook.Dispose();
                Trace("hook removed");
            });
            // 資訊用：CI 不一定有可以輸入的桌面，所以結果只記錄、不算失敗
            Step("焦點判斷與貼上（資訊）", () =>
            {
                var box = new TextBox { AcceptsReturn = true };
                var window = new Window { Width = 400, Height = 200, Content = box, Title = "paste test" };
                window.Show();
                window.Activate();
                box.Focus();
                Pump(TimeSpan.FromMilliseconds(300));
                var focus = Wait(FocusInspector.InspectAsync(), TimeSpan.FromSeconds(3));
                Trace("focus = " + focus);
                var pasted = Wait(TextInserter.InsertAsync("Voicecribe 貼上測試", restoreClipboard: true), TimeSpan.FromSeconds(5));
                Pump(TimeSpan.FromMilliseconds(300));
                Trace($"sendinput = {pasted}, text = \"{box.Text}\"");
                window.Close();
            });
            Step("快捷鍵觸發（資訊）", () =>
            {
                var hook = new KeyboardHook([HotkeyCombo.RightAlt, new HotkeyCombo([ModifierKey.LeftCtrl, ModifierKey.LeftAlt], 0x44, "D")])
                {
                    AcceptInjectedForTesting = true,
                };
                int triggered = 0;
                hook.Triggered += () => triggered++;
                hook.Install();
                const ushort RightAlt = 0xA5, LeftCtrl = 0xA2, LeftAlt = 0xA4, D = 0x44, LeftShift = 0xA0;
                Send((RightAlt, false, true), (RightAlt, true, true));
                Pump(TimeSpan.FromMilliseconds(300));
                Trace("Right Alt tap -> triggered " + triggered + " (expect 1)");
                Send((RightAlt, false, true), (LeftShift, false, false), (LeftShift, true, false), (RightAlt, true, true));
                Pump(TimeSpan.FromMilliseconds(300));
                Trace("Right Alt + Shift -> triggered " + triggered + " (expect 1)");
                Send((LeftCtrl, false, false), (LeftAlt, false, false), (D, false, false), (D, true, false), (LeftAlt, true, false), (LeftCtrl, true, false));
                Pump(TimeSpan.FromMilliseconds(300));
                Trace("Ctrl + Alt + D -> triggered " + triggered + " (expect 2)");
                hook.Dispose();
            });
            Step("快捷鍵：漏掉放開事件、按住時點滑鼠", () =>
            {
                var hook = new KeyboardHook([HotkeyCombo.RightAlt]) { AcceptInjectedForTesting = true };
                int triggered = 0;
                hook.Triggered += () => triggered++;
                hook.Install();
                try
                {
                    const ushort RightAlt = 0xA5, LeftShift = 0xA0;
                    void Tap() => Send((RightAlt, false, true), (RightAlt, true, true));
                    Tap();
                    Pump(TimeSpan.FromMilliseconds(300));
                    if (triggered != 1)
                    {
                        Trace("這台機器收不到模擬的按鍵，略過");
                        return;
                    }

                    // 按下 Shift 後 hook 收不到放開（和 Win + L 鎖定電腦時一樣），之後的快捷鍵要照樣觸發
                    Send((LeftShift, false, false));
                    Pump(TimeSpan.FromMilliseconds(100));
                    hook.AcceptInjectedForTesting = false;
                    Send((LeftShift, true, false));
                    Pump(TimeSpan.FromMilliseconds(100));
                    hook.AcceptInjectedForTesting = true;
                    Tap();
                    Pump(TimeSpan.FromMilliseconds(300));
                    Trace("missed key-up, then Right Alt tap -> triggered " + triggered + " (expect 2)");
                    if (triggered != 2) throw new InvalidOperationException("漏掉放開事件之後，快捷鍵沒有觸發");

                    // 按住快捷鍵時點滑鼠中鍵：不算單按一下
                    Send((RightAlt, false, true));
                    Pump(TimeSpan.FromMilliseconds(50));
                    ClickMiddleButton();
                    Pump(TimeSpan.FromMilliseconds(50));
                    Send((RightAlt, true, true));
                    Pump(TimeSpan.FromMilliseconds(300));
                    Trace("Right Alt + mouse click -> triggered " + triggered + " (expect 2)");
                    if (triggered != 2) throw new InvalidOperationException("按住修飾鍵點滑鼠時不應該觸發");
                    Tap();
                    Pump(TimeSpan.FromMilliseconds(300));
                    Trace("Right Alt tap -> triggered " + triggered + " (expect 3)");
                    if (triggered != 3) throw new InvalidOperationException("點過滑鼠之後，快捷鍵沒有觸發");
                }
                finally
                {
                    hook.Dispose();
                }
            });
            Step("焦點在按鈕（資訊）", () =>
            {
                var button = new Button { Content = "OK" };
                var window = new Window { Width = 300, Height = 150, Content = button, Title = "focus test" };
                window.Show();
                window.Activate();
                button.Focus();
                Pump(TimeSpan.FromMilliseconds(300));
                Trace("focus on button = " + Wait(FocusInspector.InspectAsync(), TimeSpan.FromSeconds(3)) + " (expect NotEditable)");
                window.Close();
            });
            Step("音訊轉換", () =>
            {
                // 48 kHz 立體聲 float 的 440 Hz 正弦波 1 秒 → 單聲道 16 kHz
                const int rate = 48_000;
                var bytes = new byte[rate * 2 * 4];
                for (int i = 0; i < rate; i++)
                {
                    float v = 0.5f * MathF.Sin(2 * MathF.PI * 440 * i / rate);
                    BitConverter.TryWriteBytes(bytes.AsSpan(i * 8), v);
                    BitConverter.TryWriteBytes(bytes.AsSpan(i * 8 + 4), v);
                }
                var mono = Audio.AudioRecorder.ToMono(bytes, bytes.Length, NAudio.Wave.WaveFormat.CreateIeeeFloatWaveFormat(rate, 2));
                var resampled = Audio.AudioRecorder.Resample(mono, rate, 16_000);
                float peak = resampled.Skip(1000).Take(10_000).Max(MathF.Abs);
                Trace($"mono {mono.Length}, resampled {resampled.Length} (expect ~16000), peak {peak:0.00} (expect ~0.5)");
                if (mono.Length != rate || Math.Abs(resampled.Length - 16_000) > 200 || peak is < 0.4f or > 0.6f)
                    throw new InvalidOperationException("音訊轉換結果不對");
            });
            Step("口述流程：假模型轉文字 → 紀錄 → 貼上（資訊）", () =>
            {
                var box = new TextBox();
                var window = new Window { Width = 500, Height = 200, Content = box, Title = "dictation test" };
                window.Show();
                window.Activate();
                box.Focus();
                Pump(TimeSpan.FromMilliseconds(300));
                int before = s.State.History.Count;
                var audio = new Voicecribe.Core.Audio.AudioPayload(new float[16_000 * 2], 16_000);
                Wait(s.Coordinator.ProcessForTestingAsync(audio).ContinueWith(_ => true), TimeSpan.FromSeconds(10));
                Pump(TimeSpan.FromMilliseconds(800));
                Trace($"history {before} -> {s.State.History.Count} (expect +1), state {s.Coordinator.State}, text = \"{box.Text}\"");
                if (s.State.History.Count != before + 1) throw new InvalidOperationException("沒有新增紀錄");

                // 轉文字途中取消，再撤銷
                box.Clear();
                var task = s.Coordinator.ProcessForTestingAsync(audio);
                Pump(TimeSpan.FromMilliseconds(150));
                s.Coordinator.Cancel();
                Wait(task.ContinueWith(_ => true), TimeSpan.FromSeconds(5));
                Trace($"after cancel: state {s.Coordinator.State}, toast {s.Overlay.IsShowingToast}, history {s.State.History.Count}");
                box.Focus();
                s.Overlay.HideOverlay();
                s.Coordinator.UndoForTesting();
                Pump(TimeSpan.FromMilliseconds(2000));
                Trace($"after undo: state {s.Coordinator.State}, history {s.State.History.Count} (expect +2), text = \"{box.Text}\"");
                window.Close();
            });
            Step("系統匣圖示", () =>
            {
                using var tray = new TrayIcon(s);
                Pump(TimeSpan.FromMilliseconds(200));
                foreach (var mode in new[] { AppearanceMode.Light, AppearanceMode.Dark })
                {
                    ThemeManager.Apply(mode);
                    tray.Flyout.Refresh();
                    Capture(tray.Flyout, Path.Combine(outputDirectory, $"tray-flyout-{(mode == AppearanceMode.Dark ? "dark" : "light")}.png"), show: false);
                }
            });
            Step("直接問：完整流程", () =>
            {
                int before = s.State.History.Count;
                var audio = new Voicecribe.Core.Audio.AudioPayload(new float[16_000 * 2], 16_000);
                Wait(s.Coordinator.AskForTestingAsync(audio, "選取的文字").ContinueWith(_ => true), TimeSpan.FromSeconds(15));
                Pump(TimeSpan.FromMilliseconds(300));
                var last = s.State.History[0];
                Trace($"history {before} -> {s.State.History.Count} (expect +1), kind {last.Kind}, answer = \"{last.Answer}\", visible {s.Coordinator.IsAnswerVisibleForTesting}");
                if (s.State.History.Count != before + 1 || last.Kind != HistoryKind.Ask || last.Answer?.Contains("第一點") != true)
                    throw new InvalidOperationException("沒有新增問答紀錄");
                if (!s.Coordinator.IsAnswerVisibleForTesting) throw new InvalidOperationException("回答卡片沒有顯示");
                Capture(s.Overlay, Path.Combine(outputDirectory, "overlay-answer-e2e.png"), show: false);
                if (s.Coordinator.LastTranscript != last.Answer) throw new InvalidOperationException("複製最後一筆應該複製回答");
                s.Coordinator.CloseAnswer();
                Pump(TimeSpan.FromMilliseconds(400));
                if (s.Coordinator.IsAnswerVisibleForTesting) throw new InvalidOperationException("回答卡片沒有關閉");
            });
            Step("直接問：轉文字失敗後重試", () =>
            {
                var audio = new Voicecribe.Core.Audio.AudioPayload(new float[16_000 * 2], 16_000);
                int before = s.State.History.Count;
                var working = AppCoordinator.SttProviderOverride;
                AppCoordinator.SttProviderOverride = _ => throw SttException.Server(503, "busy");
                Wait(s.Coordinator.AskForTestingAsync(audio, "選取的文字").ContinueWith(_ => true), TimeSpan.FromSeconds(5));
                AppCoordinator.SttProviderOverride = working;
                Trace($"after failure: state {s.Coordinator.State}, toast {s.Overlay.IsShowingToast}, history {s.State.History.Count}");
                if (s.Coordinator.State != DictationState.Idle || !s.Overlay.IsShowingToast)
                    throw new InvalidOperationException("轉文字失敗後沒有回到待命或沒有顯示錯誤");

                s.Coordinator.UndoForTesting();
                Pump(TimeSpan.FromMilliseconds(4000));
                Trace($"after retry: history {before} -> {s.State.History.Count} (expect +1), kind {s.State.History[0].Kind}, visible {s.Coordinator.IsAnswerVisibleForTesting}");
                if (s.State.History.Count != before + 1 || s.State.History[0].Kind != HistoryKind.Ask)
                    throw new InvalidOperationException("重試沒有完成提問");

                // 回答卡片被提示卡片換掉後，Esc 不能再被攔下來
                s.Overlay.ShowToast(ToastKind.Info, "測試");
                if (s.Coordinator.IsAnswerVisibleForTesting || s.Coordinator.IsBusy)
                    throw new InvalidOperationException("卡片已經不在畫面上，狀態還是顯示中");
                s.Overlay.HideOverlay();
                Pump(TimeSpan.FromMilliseconds(400));
            });
            Step("處理途中發生錯誤時回到待命", () =>
            {
                var audio = new Voicecribe.Core.Audio.AudioPayload(new float[16_000 * 2], 16_000);
                void Fail() => throw new InvalidOperationException("測試用的錯誤");
                s.State.HistoryChanged += Fail;
                try
                {
                    Wait(s.Coordinator.ProcessForTestingAsync(audio).ContinueWith(_ => true), TimeSpan.FromSeconds(10));
                }
                finally
                {
                    s.State.HistoryChanged -= Fail;
                }
                Trace($"state {s.Coordinator.State} (expect Idle), toast {s.Overlay.IsShowingToast}");
                if (s.Coordinator.State != DictationState.Idle) throw new InvalidOperationException("狀態卡在處理中");
                s.Overlay.HideOverlay();
                Pump(TimeSpan.FromMilliseconds(400));
            });
            Step("登入時自動啟動", () =>
            {
                bool before = LaunchAtLogin.IsEnabled();
                LaunchAtLogin.Apply(true);
                bool on = LaunchAtLogin.IsEnabled();
                LaunchAtLogin.Apply(before);
                Trace($"enabled after apply(true) = {on}, restored = {LaunchAtLogin.IsEnabled() == before}");
                if (!on) throw new InvalidOperationException("沒有寫入 Run 機碼");
            });
            Step("確認對話框", () =>
            {
                // 對話框是 modal：用計時器截圖後關掉
                var timer = new DispatcherTimer(DispatcherPriority.Normal) { Interval = TimeSpan.FromMilliseconds(400) };
                timer.Tick += (_, _) =>
                {
                    timer.Stop();
                    var dialog = Application.Current.Windows.OfType<Window>().LastOrDefault(w => w.IsVisible && w.Title == "刪除全部紀錄");
                    if (dialog is null) return;
                    try { Capture(dialog, Path.Combine(outputDirectory, "dialog-confirm-dark.png")); }
                    finally { dialog.Close(); }
                };
                timer.Start();
                bool result = Dialogs.Confirm(null, "刪除全部紀錄", "所有歷史紀錄都會被刪除，而且無法復原。", "全部刪除");
                Trace("dialog closed, result = " + result + " (expect False)");
            });
            Step("Windows 通知", () =>
            {
                // CI 的工作階段不一定能顯示通知，只記錄結果，不算失敗
                bool shown = Notifications.TryShow("Voicecribe 測試", "這是自動測試送出的通知。");
                Thread.Sleep(1500);
                Trace($"toast shown = {shown}, history = {Notifications.HistoryCount()}, failure = {Notifications.LastFailure}");
                Notifications.ClearHistory();
            });
            Step("更新內容對話框", () =>
            {
                var timer = new DispatcherTimer(DispatcherPriority.Normal) { Interval = TimeSpan.FromMilliseconds(400) };
                timer.Tick += (_, _) =>
                {
                    timer.Stop();
                    var dialog = Application.Current.Windows.OfType<Window>().LastOrDefault(w => w.IsVisible && w.Title == "Voicecribe 更新了什麼");
                    if (dialog is null) return;
                    try { Capture(dialog, Path.Combine(outputDirectory, "whats-new-dark.png")); }
                    finally { dialog.Close(); }
                };
                timer.Start();
                var releases = Voicecribe.Core.Update.WhatsNew.ReleasesFor("1.0.5", new Version(1, 0, 9), isExistingUser: true);
                Trace("whats-new releases = " + string.Join(", ", releases.Select(r => r.Version.ToString(3))));
                Dialogs.ShowWhatsNew(null, releases);
            });
            Step("關閉視窗", () => s.CloseAllWindows());
        }
        finally
        {
            try { Directory.Delete(dataDirectory, recursive: true); } catch { }
        }
        return Finish(reportPath, failures);
    }

    private static int Finish(string reportPath, int failures)
    {
        File.AppendAllText(reportPath, (failures == 0 ? "PASSED" : $"FAILED ({failures})") + Environment.NewLine);
        return failures == 0 ? 0 : 1;
    }

    private static void Seed(AppState state)
    {
        string[] apps = ["slack.exe", "outlook.exe", "code.exe", "chrome.exe", "winword.exe", "claude.exe", "line.exe", "notepad.exe"];
        string[] names = ["Slack", "Outlook", "Visual Studio Code", "Google Chrome", "Microsoft Word", "Claude", "LINE", "記事本"];
        string[] texts =
        [
            "明天下午三點的會議改到四點，地點一樣在三樓會議室。",
            "Please review the pull request before Friday.",
            "幫我把這份報告的結論整理成三個重點，語氣正式一點。",
            "晚餐想吃什麼？我覺得附近那家拉麵不錯。",
            "這個 function 在使用者沒有登入時會回傳 null，要先檢查。",
        ];
        var random = new Random(42);
        var now = DateTimeOffset.Now;
        for (int day = 0; day < 150; day++)
        {
            if (random.NextDouble() < 0.35) continue;
            int count = random.Next(1, 7);
            for (int i = 0; i < count; i++)
            {
                int app = random.Next(apps.Length);
                state.AddHistory(new HistoryEntry
                {
                    Date = now.AddDays(-day).AddMinutes(-random.Next(0, 600)),
                    Text = texts[random.Next(texts.Length)],
                    Duration = 3 + random.NextDouble() * 12,
                    AppId = apps[app],
                    AppName = names[app],
                });
            }
        }
        // 幾筆直接問的紀錄
        (string Question, string Answer)[] asks =
        [
            ("這段程式碼為什麼會回傳 null？", "因為使用者還沒登入時，`currentUser` 是 null。\n- 先檢查登入狀態\n- 或改用 **可為 null** 的型別"),
            ("幫我把選取的內容翻譯成英文。", "The meeting has been moved to 4 PM, same room on the third floor."),
            ("這封信的重點是什麼？", "1. 下週一前要交報告\n2. 預算再減 10%\n3. 需要你確認時程"),
        ];
        for (int i = 0; i < asks.Length; i++)
        {
            state.AddHistory(new HistoryEntry
            {
                Date = now.AddMinutes(-20 - i * 90),
                Kind = HistoryKind.Ask,
                Text = asks[i].Question,
                Answer = asks[i].Answer,
                Duration = 3 + i,
                AppId = "code.exe",
                AppName = "Visual Studio Code",
            });
        }
        foreach (var term in new[] { "Voicecribe", "Cohere", "vLLM", "王小明", "Kubernetes", "台積電" })
            state.AddTerm(term);
    }

    private static string? _reportPath;
    private static readonly System.Diagnostics.Stopwatch Clock = System.Diagnostics.Stopwatch.StartNew();

    private static void Trace(string message)
    {
        if (_reportPath is not null)
            File.AppendAllText(_reportPath, $"       {Clock.ElapsedMilliseconds,7} ms  {message}{Environment.NewLine}");
    }

    /// <summary>浮出面板之類的元件：放進一個沒有顯示的視窗，用它需要的大小畫成 PNG。</summary>
    private static void CapturePanel(FrameworkElement panel, string path)
    {
        var host = new Window { Content = panel };
        host.SetResourceReference(Control.BackgroundProperty, "WindowBg");
        panel.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        panel.Arrange(new Rect(panel.DesiredSize));
        panel.UpdateLayout();
        Capture(host, path, at: new Size(Math.Ceiling(panel.DesiredSize.Width), Math.Ceiling(panel.DesiredSize.Height)));
        host.Close();
    }

    /// <summary>不顯示視窗，直接量測、排版內容再畫成 PNG（CI 的工作階段可能沒有桌面）。</summary>
    private static void Capture(Window window, string path, bool show = true, Size? at = null)
    {
        Trace("capture start " + Path.GetFileName(path));
        var element = (FrameworkElement)window.Content;
        Size size;
        if (show)
        {
            size = at is { } forced ? forced
                : window.IsVisible && element.ActualWidth > 0
                ? new Size(element.ActualWidth + element.Margin.Left + element.Margin.Right, element.ActualHeight + element.Margin.Top + element.Margin.Bottom)
                : new Size(double.IsNaN(window.Width) ? 900 : window.Width, double.IsNaN(window.Height) ? 600 : window.Height);
            // 固定大小，避免之後的排版用沒有大小的視窗重新量測
            element.Width = Math.Max(1, size.Width - element.Margin.Left - element.Margin.Right);
            element.Height = Math.Max(1, size.Height - element.Margin.Top - element.Margin.Bottom);
            element.Measure(size);
            element.Arrange(new Rect(size));
        }
        else
        {
            element.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            var desired = element.DesiredSize;
            element.Arrange(new Rect(desired));
            size = new Size(Math.Max(1, desired.Width), Math.Max(1, desired.Height));
        }
        element.UpdateLayout();
        Trace("layout done");

        var bitmap = new RenderTargetBitmap((int)Math.Ceiling(size.Width), (int)Math.Ceiling(size.Height), 96, 96, PixelFormats.Pbgra32);
        var background = new DrawingVisual();
        using (var context = background.RenderOpen())
            context.DrawRectangle((show ? window.Background : null) ?? new SolidColorBrush(Color.FromRgb(0x80, 0x80, 0x80)), null, new Rect(size));
        bitmap.Render(background);
        bitmap.Render(element);
        Trace("rendered");
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using (var stream = File.Create(path))
            encoder.Save(stream);

        if (show)
        {
            element.Width = double.NaN;
            element.Height = double.NaN;
        }
        Trace("saved");
    }

    private static void Send(params (ushort Vk, bool Up, bool Extended)[] keys)
    {
        var inputs = keys.Select(k => Native.NativeMethods.KeyInput(k.Vk, k.Up, k.Extended)).ToArray();
        Native.NativeMethods.SendInput((uint)inputs.Length, inputs, Native.NativeMethods.INPUT.Size);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);

    private static void ClickMiddleButton()
    {
        const uint middleDown = 0x0020, middleUp = 0x0040;
        mouse_event(middleDown, 0, 0, 0, UIntPtr.Zero);
        mouse_event(middleUp, 0, 0, 0, UIntPtr.Zero);
    }

    private static T? Wait<T>(Task<T> task, TimeSpan timeout)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (!task.IsCompleted && DateTime.UtcNow < deadline)
            Pump(TimeSpan.FromMilliseconds(20));
        return task.IsCompletedSuccessfully ? task.Result : default;
    }

    private static void Pump(TimeSpan duration)
    {
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer(DispatcherPriority.Normal) { Interval = duration };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            frame.Continue = false;
        };
        timer.Start();
        Dispatcher.PushFrame(frame);
    }
}
