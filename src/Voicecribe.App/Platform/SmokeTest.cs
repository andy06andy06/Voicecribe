using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Overlay;
using Voicecribe.App.Theme;
using Voicecribe.App.Views;
using Voicecribe.Core.Models;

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
        Directory.CreateDirectory(outputDirectory);
        string reportPath = Path.Combine(outputDirectory, "report.txt");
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
                ThemeManager.Initialize(AppearanceMode.Light);
                var overlay = new OverlayWindow();
                var hook = new KeyboardHook(state.Settings.DictationHotkeys);
                services = new AppServices(state, hook, overlay, new AppCoordinator(state, hook, overlay));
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
                        s.Main.ShowPage(page);
                        Capture(s.Main, Path.Combine(outputDirectory, $"main-{page}-{suffix}.png"));
                    });
                }
                foreach (var tab in new[] { "general", "service", "about" })
                {
                    Step($"設定 {tab} ({suffix})", () =>
                    {
                        var window = new SettingsWindow(s);
                        window.ShowTab(tab);
                        Capture(window, Path.Combine(outputDirectory, $"settings-{tab}-{suffix}.png"));
                        window.Close();
                    });
                }
                Step($"引導 ({suffix})", () =>
                {
                    var window = new OnboardingWindow(s);
                    Capture(window, Path.Combine(outputDirectory, $"onboarding-{suffix}.png"));
                    window.Close();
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
        foreach (var term in new[] { "Voicecribe", "Cohere", "vLLM", "王小明", "Kubernetes", "台積電" })
            state.AddTerm(term);
    }

    private static void Capture(Window window, string path, bool show = true)
    {
        if (show)
        {
            window.ShowActivated = false;
            window.WindowStartupLocation = WindowStartupLocation.Manual;
            window.Left = 0;
            window.Top = 0;
            window.Show();
        }
        Pump(TimeSpan.FromMilliseconds(150));
        window.UpdateLayout();

        var element = (FrameworkElement)window.Content;
        double width = Math.Max(1, show ? window.ActualWidth : element.ActualWidth + element.Margin.Left + element.Margin.Right);
        double height = Math.Max(1, show ? window.ActualHeight : element.ActualHeight + element.Margin.Top + element.Margin.Bottom);
        Visual target = show ? element : window;
        if (show)
        {
            width = element.ActualWidth;
            height = element.ActualHeight;
        }

        var visual = new DrawingVisual();
        using (var context = visual.RenderOpen())
        {
            var background = show ? window.Background : new SolidColorBrush(Color.FromRgb(0x80, 0x80, 0x80));
            context.DrawRectangle(background ?? Brushes.White, null, new Rect(0, 0, width, height));
            context.DrawRectangle(new VisualBrush(target) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top },
                null, new Rect(0, 0, width, height));
        }
        var bitmap = new RenderTargetBitmap((int)Math.Ceiling(width), (int)Math.Ceiling(height), 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var stream = File.Create(path);
        encoder.Save(stream);

        if (show) window.Hide();
    }

    private static void Pump(TimeSpan duration)
    {
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = duration };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            frame.Continue = false;
        };
        timer.Start();
        Dispatcher.PushFrame(frame);
    }
}
