using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows;
using System.Net.Http;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using Voicecribe.App.Audio;
using Voicecribe.App.Controls;
using Voicecribe.App.Platform;
using Voicecribe.App.Theme;
using Voicecribe.Core.Audio;
using Voicecribe.Core.Llm;
using Voicecribe.Core.Models;
using Voicecribe.Core.Stt;

namespace Voicecribe.App.Views;

public partial class SettingsWindow : Window
{
    private static readonly TranscriptionLanguage[] Languages = [TranscriptionLanguage.Auto, TranscriptionLanguage.ZhTw, TranscriptionLanguage.En];
    private static readonly int[] MaxDurations = [60, 120, 300, 600, 900];
    private static readonly int[] TypingSpeeds = [20, 30, 40, 50, 60, 80, 100, 120];

    private readonly AppServices _services;
    private readonly HotkeyRecorder _recorder;
    private readonly HotkeyRecorder _askRecorder;
    private bool _loading;

    public SettingsWindow(AppServices services)
    {
        _services = services;
        InitializeComponent();
        ThemeManager.Attach(this);
        _ = new SelectionIndicator(TabGroup, TabHighlight, [TabGeneral, TabService, TabAbout]);

        _recorder = new HotkeyRecorder(services.Hook, services.State);
        HotkeyHost.Content = _recorder;
        _askRecorder = new HotkeyRecorder(services.Hook, services.State, ask: true);
        AskHotkeyHost.Content = _askRecorder;
        // 兩個框共用鍵盤 hook：一個開始錄製時，另一個停下來
        _recorder.RecordingStarted += () => _askRecorder.StopRecording();
        _askRecorder.RecordingStarted += () => _recorder.StopRecording();

        LanguageBox.ItemsSource = Languages.Select(l => l.DisplayName()).ToList();
        MaxDurationBox.ItemsSource = MaxDurations.Select(s => $"{s / 60} 分鐘").ToList();

        VersionText.Text = "版本 " + AutoUpdater.CurrentVersion.ToString(3);
        if (services.Updater is { } updater)
        {
            updater.Changed += RefreshUpdate;
            Closed += (_, _) => updater.Changed -= RefreshUpdate;
        }
        RefreshUpdate();
        DataFolderText.Text = services.State.DataDirectory;

        // 只記住大小；位置每次都置中在主視窗上
        WindowPlacement.Restore(this, BoundsPath, restorePosition: false);

        LoadFromSettings();
        _services.State.SettingsChanged += OnSettingsChanged;
        Closed += (_, _) => _services.State.SettingsChanged -= OnSettingsChanged;
        Deactivated += (_, _) =>
        {
            _recorder.StopRecording();
            _askRecorder.StopRecording();
        };
        Activated += (_, _) =>
        {
            UpdateMicrophoneWarning();
            LoadMicrophones();
        };
    }

    /// <summary>展開「進階設定」（測試截圖用）。</summary>
    internal void ExpandAdvanced() => AdvancedToggle.IsChecked = true;

    /// <summary>展開潤飾指示（測試截圖用）。</summary>
    internal void ExpandPolishPrompt() => PolishPromptToggle.IsChecked = true;

    /// <summary>展開直接問指示（測試截圖用）。</summary>
    internal void ExpandAskPrompt() => AskPromptToggle.IsChecked = true;

    /// <summary>捲到最下面（測試截圖用）。</summary>
    internal void ScrollToEnd()
    {
        Scroller.UpdateLayout();
        Scroller.ScrollToEnd();
        Scroller.UpdateLayout();
    }

    public void ShowTab(string tab)
    {
        (tab switch
        {
            "service" => TabService,
            "about" => TabAbout,
            _ => TabGeneral,
        }).IsChecked = true;
    }

    private string BoundsPath => Path.Combine(_services.State.DataDirectory, "settings-window.json");

    protected override void OnClosing(System.ComponentModel.CancelEventArgs e)
    {
        if (IsVisible) WindowPlacement.Save(this, BoundsPath);
        SaveServiceFields();
        SaveLlmFields();
        SavePolishPrompt();
        SaveAskPrompt();
        _recorder.StopRecording();
        _askRecorder.StopRecording();
        base.OnClosing(e);
    }

    private void OnSettingsChanged(AppSettings old, AppSettings updated) => LoadFromSettings(old);

    /// <param name="old">改動前的設定；有給時只更新跟著改的部分（列舉麥克風、重建清單比較花時間）。</param>
    private void LoadFromSettings(AppSettings? old = null)
    {
        _loading = true;
        var s = _services.State.Settings;

        LanguageBox.SelectedIndex = Array.IndexOf(Languages, s.Language);
        AppearanceSystem.IsChecked = s.Appearance == AppearanceMode.System;
        AppearanceLight.IsChecked = s.Appearance == AppearanceMode.Light;
        AppearanceDark.IsChecked = s.Appearance == AppearanceMode.Dark;
        MaxDurationBox.SelectedIndex = NearestIndex(MaxDurations, s.MaxRecordingSeconds);

        if (old is null || old.TypingWpm != s.TypingWpm)
        {
            var speeds = TypingSpeeds.ToList();
            int wpm = (int)Math.Round(s.TypingWpm);
            if (!speeds.Contains(wpm)) speeds.Add(wpm);
            speeds.Sort();
            TypingSpeedBox.ItemsSource = speeds.Select(v => $"{v} 字／分鐘").ToList();
            TypingSpeedBox.Tag = speeds;
            TypingSpeedBox.SelectedIndex = speeds.IndexOf(wpm);
        }

        if (old is null || old.MicrophoneDeviceId != s.MicrophoneDeviceId) LoadMicrophones();

        TraditionalToggle.IsChecked = s.ConvertToTraditional;
        SoundsToggle.IsChecked = s.InteractionSounds;
        MuteToggle.IsChecked = s.MuteWhileDictating;
        RestoreClipboardToggle.IsChecked = s.RestoreClipboard;
        LaunchToggle.IsChecked = s.LaunchAtLogin;
        AutoUpdateToggle.IsChecked = s.AutoUpdate;
        DictionaryToggle.IsChecked = s.LlmSendDictionary;

        if (!EndpointBox.IsKeyboardFocused) EndpointBox.Text = s.SttEndpoint;
        if (!ModelBox.IsKeyboardFocused) ModelBox.Text = s.SttModel;
        if (!ApiKeyBox.IsKeyboardFocused) ApiKeyBox.Password = s.SttApiKey;
        AdvancedSummary.Text = s.SttModel;

        if (!LlmEndpointBox.IsKeyboardFocused) LlmEndpointBox.Text = s.LlmEndpoint;
        if (!LlmModelBox.IsKeyboardFocused) LlmModelBox.Text = s.LlmModel;
        if (!LlmApiKeyBox.IsKeyboardFocused) LlmApiKeyBox.Password = s.LlmApiKey;
        if (!PolishPromptBox.IsKeyboardFocused) PolishPromptBox.Text = s.PolishSystemPrompt;
        if (!AskPromptBox.IsKeyboardFocused) AskPromptBox.Text = s.AskSystemPrompt;
        string askPrompt = s.AskSystemPrompt.Trim();
        AskPromptSummary.Text = askPrompt.Length == 0 || askPrompt == AppSettings.DefaultAskSystemPrompt ? "預設" : "已自訂";
        LlmAdvancedSummary.Text = s.LlmModel;
        string prompt = s.PolishSystemPrompt.Trim();
        PolishPromptSummary.Text = prompt.Length == 0 || prompt == AppSettings.DefaultPolishSystemPrompt ? "預設" : "已自訂";
        UpdatePipeline(s);
        UpdateEndpointPreview();
        // 讀登錄檔；視窗切回來（Activated）時也會檢查，設定改動時不用每次讀
        if (old is null) UpdateMicrophoneWarning();
        _loading = false;
    }

    private static int NearestIndex(int[] values, double target)
    {
        int best = 0;
        for (int i = 1; i < values.Length; i++)
            if (Math.Abs(values[i] - target) < Math.Abs(values[best] - target)) best = i;
        return best;
    }

    // ---- 分頁 ----

    private void OnTabChecked(object sender, RoutedEventArgs e)
    {
        if (GeneralPanel is null) return;
        GeneralPanel.Visibility = TabGeneral.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        ServicePanel.Visibility = TabService.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        AboutPanel.Visibility = TabAbout.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        Scroller.ScrollToTop();
        if (TabGeneral.IsChecked != true)
        {
            _recorder.StopRecording();
            _askRecorder.StopRecording();
        }
    }

    // ---- 一般 ----

    private void OnLanguageChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || LanguageBox.SelectedIndex < 0) return;
        var value = Languages[LanguageBox.SelectedIndex];
        _services.State.UpdateSettings(s => s with { Language = value });
    }

    private void OnAppearanceChecked(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        AppearanceMode? value =
            sender == AppearanceSystem ? AppearanceMode.System
            : sender == AppearanceLight ? AppearanceMode.Light
            : sender == AppearanceDark ? AppearanceMode.Dark
            : null;
        if (value is { } mode) _services.State.UpdateSettings(s => s with { Appearance = mode });
    }

    private void OnMaxDurationChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || MaxDurationBox.SelectedIndex < 0) return;
        var value = MaxDurations[MaxDurationBox.SelectedIndex];
        _services.State.UpdateSettings(s => s with { MaxRecordingSeconds = value });
    }

    private void OnTypingSpeedChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || TypingSpeedBox.SelectedIndex < 0 || TypingSpeedBox.Tag is not List<int> speeds) return;
        var value = speeds[TypingSpeedBox.SelectedIndex];
        _services.State.UpdateSettings(s => s with { TypingWpm = value });
    }

    private void LoadMicrophones()
    {
        var microphones = AudioDevices.Microphones();
        var selectedId = _services.State.Settings.MicrophoneDeviceId;
        var selected = selectedId is null ? null : microphones.FirstOrDefault(m => m.Id == selectedId);
        bool missing = selectedId is not null && selected is null;

        if (selected is not null)
        {
            MicrophoneName.Text = selected.Name;
        }
        else
        {
            var defaultName = AudioDevices.DefaultMicrophoneName();
            MicrophoneName.Text = defaultName is null ? "自動偵測" : $"自動偵測（{defaultName}）";
        }

        MicrophoneStatus.Text = microphones.Count == 0
            ? "找不到麥克風。"
            : missing ? "選的麥克風沒有接上，暫時使用系統預設。" : "口述時使用的麥克風。";
    }

    private void OnPickMicrophone(object sender, RoutedEventArgs e)
    {
        ShowMicrophonePicker();
        LoadMicrophones();
    }

    /// <summary>開啟麥克風選單（測試截圖也會用）。</summary>
    internal MicrophonePickerWindow CreateMicrophonePicker() => new(_services.State, this);

    private void ShowMicrophonePicker() => CreateMicrophonePicker().ShowDialog();

    private void UpdateMicrophoneWarning()
    {
        bool blocked = MicrophonePermission.IsBlocked();
        bool wasVisible = MicrophoneWarning.Visibility == Visibility.Visible;
        MicrophoneWarning.Visibility = blocked ? Visibility.Visible : Visibility.Collapsed;
        if (blocked && !wasVisible && IsLoaded) Motion.Reveal(MicrophoneWarning);
    }

    private void OnOpenMicrophonePrivacy(object sender, RoutedEventArgs e) => MicrophonePermission.OpenSettings();

    private void OnToggleClick(object sender, RoutedEventArgs e)
    {
        if (_loading || sender is not CheckBox toggle) return;
        bool on = toggle.IsChecked == true;
        if (toggle == TraditionalToggle) _services.State.UpdateSettings(s => s with { ConvertToTraditional = on });
        else if (toggle == SoundsToggle) _services.State.UpdateSettings(s => s with { InteractionSounds = on });
        else if (toggle == MuteToggle) _services.State.UpdateSettings(s => s with { MuteWhileDictating = on });
        else if (toggle == RestoreClipboardToggle) _services.State.UpdateSettings(s => s with { RestoreClipboard = on });
        else if (toggle == LaunchToggle) _services.State.UpdateSettings(s => s with { LaunchAtLogin = on });
        else if (toggle == AutoUpdateToggle) _services.State.UpdateSettings(s => s with { AutoUpdate = on });
        else if (toggle == DictionaryToggle) _services.State.UpdateSettings(s => s with { LlmSendDictionary = on });
    }

    // ---- 更新 ----

    private void RefreshUpdate()
    {
        var updater = _services.Updater;
        var phase = updater?.Phase ?? UpdatePhase.NotInstalled;
        UpdateStatusText.Text = updater?.StatusText ?? "只有用安裝程式安裝的版本可以自動更新。";
        UpdateTitle.Text = phase == UpdatePhase.Ready ? "有新版本" : "檢查更新";
        UpdateButton.Content = phase == UpdatePhase.Ready ? "立即更新" : "檢查更新";
        UpdateButton.IsEnabled = phase is UpdatePhase.Idle or UpdatePhase.UpToDate or UpdatePhase.Failed or UpdatePhase.Ready;
        AutoUpdateToggle.IsEnabled = phase != UpdatePhase.NotInstalled;
    }

    private void OnUpdateButtonClick(object sender, RoutedEventArgs e)
    {
        if (_services.Updater is not { } updater) return;
        if (updater.Phase == UpdatePhase.Ready) updater.InstallNow();
        else _ = updater.CheckNowAsync();
    }

    // ---- 服務 ----

    /// <summary>「進階設定」展開或收合：子項目淡入、箭頭轉向下；收合時右邊顯示目前的模型名稱。</summary>
    private void OnAdvancedToggled(object sender, RoutedEventArgs e)
    {
        if (AdvancedPanel is null) return;
        bool open = AdvancedToggle.IsChecked == true;
        AdvancedPanel.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        AdvancedSummary.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        AdvancedChevronRotation.Angle = open ? 90 : 0;
        if (open && IsLoaded) Motion.Reveal(AdvancedPanel, offsetY: 4);
    }

    private void OnServiceFieldLostFocus(object sender, RoutedEventArgs e) => SaveServiceFields();

    private void OnServiceFieldKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter) SaveServiceFields();
    }

    private void SaveServiceFields()
    {
        if (_loading) return;
        string endpoint = EndpointBox.Text.Trim();
        string model = ModelBox.Text.Trim();
        string apiKey = ApiKeyBox.Password.Trim();
        _services.State.UpdateSettings(s => s with
        {
            SttEndpoint = endpoint.Length == 0 ? new AppSettings().SttEndpoint : endpoint,
            SttModel = model.Length == 0 ? new AppSettings().SttModel : model,
            SttApiKey = apiKey,
        });
        UpdateEndpointPreview();
    }

    private void UpdateEndpointPreview()
    {
        try
        {
            var text = EndpointBox.Text.Trim();
            EndpointPreview.Text = "會呼叫 " + TranscribeHttpProvider.TranscriptionsUri(text.Length == 0 ? new AppSettings().SttEndpoint : text);
            EndpointPreview.SetResourceReference(TextBlock.ForegroundProperty, "TextTertiary");
        }
        catch (SttException ex)
        {
            EndpointPreview.Text = ex.Message;
            EndpointPreview.SetResourceReference(TextBlock.ForegroundProperty, "Danger");
        }
    }

    private async void OnTestClick(object sender, RoutedEventArgs e)
    {
        SaveServiceFields();
        var settings = _services.State.Settings;
        TestButton.IsEnabled = false;
        TestResult.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        TestResult.Text = "連線中…";
        TestResult.Visibility = Visibility.Visible;
        try
        {
            var provider = AppCoordinator.CreateProvider(settings);
            var silence = new AudioPayload(new float[AudioRecorder.TargetSampleRate], AudioRecorder.TargetSampleRate);
            await provider.TranscribeAsync(new TranscriptionRequest(silence, settings.Language));
            TestResult.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            TestResult.Text = "✅ 已連線";
            Motion.Reveal(TestResult, offsetY: 4);
        }
        catch (Exception ex)
        {
            TestResult.SetResourceReference(TextBlock.ForegroundProperty, "Danger");
            TestResult.Text = ex is SttException ? ex.Message : "連線失敗：" + ex.Message;
            Motion.Reveal(TestResult, offsetY: 4);
        }
        finally
        {
            TestButton.IsEnabled = true;
        }
    }

    // ---- 文字模型與潤飾 ----

    /// <summary>服務頁上方的流程：顯示兩個模型的名稱。</summary>
    private void UpdatePipeline(AppSettings s)
    {
        PipelineSttDetail.Text = $"{s.SttModel} · 把聲音轉成文字";
        PipelineLlmDetail.Text = $"{s.LlmModel} · 潤飾文字、回答直接問";
        PipelineLlmFrame.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, "ModelTwoBg");
        PipelineLlmFrame.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, "ModelTwoBorder");
        PipelineLlmFrame.StrokeDashArray = null;
        foreach (var (badge, text) in new[] { (PipelineLlmBadge, PipelineLlmBadgeText), (LlmSectionBadge, LlmSectionBadgeText) })
        {
            badge.SetResourceReference(Border.BackgroundProperty, "ModelTwo");
            text.SetResourceReference(TextBlock.ForegroundProperty, "ModelTwoBadgeText");
        }
    }

    /// <summary>潤飾指示展開或收合；收合時右邊顯示「預設」或「已自訂」。</summary>
    private void OnPolishPromptToggled(object sender, RoutedEventArgs e)
    {
        if (PolishPromptPanel is null) return;
        bool open = PolishPromptToggle.IsChecked == true;
        PolishPromptPanel.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        PolishPromptSummary.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        PolishPromptChevronRotation.Angle = open ? 90 : 0;
        if (open && IsLoaded) Motion.Reveal(PolishPromptPanel, offsetY: 4);
    }

    private void OnLlmAdvancedToggled(object sender, RoutedEventArgs e)
    {
        if (LlmAdvancedPanel is null) return;
        bool open = LlmAdvancedToggle.IsChecked == true;
        LlmAdvancedPanel.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        LlmAdvancedSummary.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        LlmAdvancedChevronRotation.Angle = open ? 90 : 0;
        if (open && IsLoaded) Motion.Reveal(LlmAdvancedPanel, offsetY: 4);
    }

    private static readonly HttpClient ModelListHttp = new() { Timeout = TimeSpan.FromSeconds(10) };
    private CancellationTokenSource? _modelListCts;

    /// <summary>
    /// 模型名稱旁的箭頭：向伺服器（例如 LiteLLM）取得模型清單，顯示在下拉選單裡，點一下就填入。
    /// 連不上時選單裡顯示原因，照樣可以自己輸入。
    /// </summary>
    private async void OnModelListClick(object sender, RoutedEventArgs e)
    {
        if (sender is not Button button) return;
        bool stt = (string?)button.Tag == "stt";
        // 先存下目前輸入的位址和 API Key，清單才會依新的設定取得
        if (stt) SaveServiceFields(); else SaveLlmFields();
        var settings = _services.State.Settings;
        var box = stt ? ModelBox : LlmModelBox;
        string endpoint = stt ? settings.SttEndpoint : settings.LlmEndpoint;
        string apiKey = stt ? settings.SttApiKey : settings.LlmApiKey;

        var menu = new ContextMenu
        {
            PlacementTarget = box,
            Placement = PlacementMode.Bottom,
            MinWidth = box.ActualWidth + button.ActualWidth + 4,
        };
        menu.Items.Add(StatusItem("正在取得模型清單…"));
        menu.IsOpen = true;

        _modelListCts?.Cancel();
        var cts = _modelListCts = new CancellationTokenSource();
        try
        {
            var list = await ModelCatalog.FetchAsync(ModelListHttp, endpoint, apiKey,
                stt ? ModelKind.Transcription : ModelKind.Chat, cts.Token);
            if (cts.IsCancellationRequested) return;
            menu.Items.Clear();
            if (list.Names.Count == 0) menu.Items.Add(StatusItem("伺服器沒有回傳任何模型"));
            string current = box.Text.Trim();
            foreach (var name in list.Names)
            {
                var item = new MenuItem { Header = name == current ? "✓  " + name : name };
                item.Click += (_, _) =>
                {
                    box.Text = name;
                    if (stt) SaveServiceFields(); else SaveLlmFields();
                };
                menu.Items.Add(item);
            }
        }
        catch (OperationCanceledException) when (cts.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            if (cts.IsCancellationRequested) return;
            menu.Items.Clear();
            menu.Items.Add(StatusItem(ex is ModelCatalogException ? ex.Message : "取得模型清單失敗：" + ex.Message));
        }
    }

    private static MenuItem StatusItem(string text)
    {
        var item = new MenuItem { Header = text, IsEnabled = false, Cursor = Cursors.Arrow };
        item.SetResourceReference(ForegroundProperty, "TextSecondary");
        return item;
    }

    private void OnLlmFieldLostFocus(object sender, RoutedEventArgs e) => SaveLlmFields();

    private void OnLlmFieldKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter) SaveLlmFields();
    }

    private void SaveLlmFields()
    {
        if (_loading) return;
        string endpoint = LlmEndpointBox.Text.Trim();
        string model = LlmModelBox.Text.Trim();
        string apiKey = LlmApiKeyBox.Password.Trim();
        _services.State.UpdateSettings(s => s with
        {
            LlmEndpoint = endpoint.Length == 0 ? new AppSettings().LlmEndpoint : endpoint,
            LlmModel = model,
            LlmApiKey = apiKey,
        });
    }

    // System Prompt 可以換行，所以只在離開文字框時存檔（不是按 Enter）。
    private void OnPolishPromptLostFocus(object sender, RoutedEventArgs e) => SavePolishPrompt();

    private void SavePolishPrompt()
    {
        if (_loading) return;
        string prompt = PolishPromptBox.Text;
        if (prompt == _services.State.Settings.PolishSystemPrompt) return;
        _services.State.UpdateSettings(s => s with { PolishSystemPrompt = prompt });
    }

    private void OnAskPromptToggled(object sender, RoutedEventArgs e)
    {
        if (AskPromptPanel is null) return;
        bool open = AskPromptToggle.IsChecked == true;
        AskPromptPanel.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        AskPromptSummary.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        AskPromptChevronRotation.Angle = open ? 90 : 0;
        if (open && IsLoaded) Motion.Reveal(AskPromptPanel, offsetY: 4);
    }

    private void OnAskPromptLostFocus(object sender, RoutedEventArgs e) => SaveAskPrompt();

    private void SaveAskPrompt()
    {
        if (_loading) return;
        string prompt = AskPromptBox.Text;
        if (prompt == _services.State.Settings.AskSystemPrompt) return;
        _services.State.UpdateSettings(s => s with { AskSystemPrompt = prompt });
    }

    private void OnResetAskPrompt(object sender, RoutedEventArgs e)
    {
        AskPromptBox.Text = AppSettings.DefaultAskSystemPrompt;
        _services.State.UpdateSettings(s => s with { AskSystemPrompt = AppSettings.DefaultAskSystemPrompt });
    }

    private void OnResetPolishPrompt(object sender, RoutedEventArgs e)
    {
        PolishPromptBox.Text = AppSettings.DefaultPolishSystemPrompt;
        _services.State.UpdateSettings(s => s with { PolishSystemPrompt = AppSettings.DefaultPolishSystemPrompt });
    }

    private async void OnLlmTestClick(object sender, RoutedEventArgs e)
    {
        SaveLlmFields();
        SavePolishPrompt();
        var settings = _services.State.Settings;
        LlmTestButton.IsEnabled = false;
        LlmTestResult.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        LlmTestResult.Text = "連線中…";
        LlmTestResult.Visibility = Visibility.Visible;
        try
        {
            var request = new ChatRequest(
                PolishPrompt.System(settings.EffectivePolishSystemPrompt, []),
                PolishPrompt.UserMessage("嗯那個測試一下"));
            await AppCoordinator.CreateLlmProvider(settings).CompleteAsync(request);
            LlmTestResult.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            LlmTestResult.Text = "✅ 已連線";
            Motion.Reveal(LlmTestResult, offsetY: 4);
        }
        catch (Exception ex)
        {
            LlmTestResult.SetResourceReference(TextBlock.ForegroundProperty, "Danger");
            LlmTestResult.Text = ex is LlmException ? ex.Message : "連線失敗：" + ex.Message;
            Motion.Reveal(LlmTestResult, offsetY: 4);
        }
        finally
        {
            LlmTestButton.IsEnabled = true;
        }
    }

    // ---- 關於 ----

    private void OnOpenDataFolder(object sender, RoutedEventArgs e) => OpenPath(_services.State.DataDirectory);

    private void OnOpenLog(object sender, RoutedEventArgs e)
    {
        if (!File.Exists(Log.FilePath)) Log.Info("建立紀錄檔");
        OpenPath(Log.FilePath);
    }

    private void OnShowOnboarding(object sender, RoutedEventArgs e) => _services.ShowOnboarding();

    private static void OpenPath(string path)
    {
        try
        {
            Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            Log.Error("無法開啟 " + path, ex);
        }
    }
}
