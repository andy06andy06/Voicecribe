using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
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
    private List<AudioDeviceInfo> _microphones = [];
    private bool _loading;

    public SettingsWindow(AppServices services)
    {
        _services = services;
        InitializeComponent();
        ThemeManager.Attach(this);
        _ = new SelectionIndicator(TabGroup, TabHighlight, [TabGeneral, TabService, TabAbout]);

        _recorder = new HotkeyRecorder(services.Hook, services.State);
        HotkeyHost.Content = _recorder;

        LanguageBox.ItemsSource = Languages.Select(l => l.DisplayName()).ToList();
        MaxDurationBox.ItemsSource = MaxDurations.Select(s => $"{s / 60} 分鐘").ToList();

        VersionText.Text = "版本 " + (Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "0.1.0");
        DataFolderText.Text = services.State.DataDirectory;

        // 只記住大小；位置每次都置中在主視窗上
        WindowPlacement.Restore(this, BoundsPath, restorePosition: false);

        LoadFromSettings();
        _services.State.SettingsChanged += OnSettingsChanged;
        Closed += (_, _) => _services.State.SettingsChanged -= OnSettingsChanged;
        Deactivated += (_, _) => _recorder.StopRecording();
        Activated += (_, _) => UpdateMicrophoneWarning();
    }

    /// <summary>展開「進階設定」（測試截圖用）。</summary>
    internal void ExpandAdvanced() => AdvancedToggle.IsChecked = true;

    /// <summary>展開潤飾指示（測試截圖用）。</summary>
    internal void ExpandPolishPrompt() => PolishPromptToggle.IsChecked = true;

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
        _recorder.StopRecording();
        base.OnClosing(e);
    }

    private void OnSettingsChanged(AppSettings old, AppSettings updated) => LoadFromSettings();

    private void LoadFromSettings()
    {
        _loading = true;
        var s = _services.State.Settings;

        LanguageBox.SelectedIndex = Array.IndexOf(Languages, s.Language);
        AppearanceSystem.IsChecked = s.Appearance == AppearanceMode.System;
        AppearanceLight.IsChecked = s.Appearance == AppearanceMode.Light;
        AppearanceDark.IsChecked = s.Appearance == AppearanceMode.Dark;
        MaxDurationBox.SelectedIndex = NearestIndex(MaxDurations, s.MaxRecordingSeconds);

        var speeds = TypingSpeeds.ToList();
        int wpm = (int)Math.Round(s.TypingWpm);
        if (!speeds.Contains(wpm)) speeds.Add(wpm);
        speeds.Sort();
        TypingSpeedBox.ItemsSource = speeds.Select(v => $"{v} 字／分鐘").ToList();
        TypingSpeedBox.Tag = speeds;
        TypingSpeedBox.SelectedIndex = speeds.IndexOf(wpm);

        LoadMicrophones();

        TraditionalToggle.IsChecked = s.ConvertToTraditional;
        SoundsToggle.IsChecked = s.InteractionSounds;
        MuteToggle.IsChecked = s.MuteWhileDictating;
        RestoreClipboardToggle.IsChecked = s.RestoreClipboard;
        LaunchToggle.IsChecked = s.LaunchAtLogin;
        MockToggle.IsChecked = s.SttUseMock;
        PromptToggle.IsChecked = s.SttSendDictionaryPrompt;
        LlmMockToggle.IsChecked = s.LlmUseMock;
        PolishToggle.IsChecked = s.PolishEnabled;

        if (!EndpointBox.IsKeyboardFocused) EndpointBox.Text = s.SttEndpoint;
        if (!ModelBox.IsKeyboardFocused) ModelBox.Text = s.SttModel;
        if (!ApiKeyBox.IsKeyboardFocused) ApiKeyBox.Password = s.SttApiKey;
        // 用 Mock 時伺服器欄位不會被用到：變淡且不能改（Mock 開關在進階設定裡）
        ServerFields.Opacity = ServerAdvancedFields.Opacity = s.SttUseMock ? 0.45 : 1;
        ServerFields.IsEnabled = ServerAdvancedFields.IsEnabled = !s.SttUseMock;
        AdvancedSummary.Text = s.SttUseMock ? "使用 Mock" : s.SttModel;

        if (!LlmEndpointBox.IsKeyboardFocused) LlmEndpointBox.Text = s.LlmEndpoint;
        if (!LlmModelBox.IsKeyboardFocused) LlmModelBox.Text = s.LlmModel;
        if (!LlmApiKeyBox.IsKeyboardFocused) LlmApiKeyBox.Password = s.LlmApiKey;
        if (!PolishPromptBox.IsKeyboardFocused) PolishPromptBox.Text = s.PolishSystemPrompt;
        LlmServerFields.Opacity = LlmServerAdvancedFields.Opacity = s.LlmUseMock ? 0.45 : 1;
        LlmServerFields.IsEnabled = LlmServerAdvancedFields.IsEnabled = !s.LlmUseMock;
        LlmAdvancedSummary.Text = s.LlmUseMock ? "使用 Mock" : s.LlmModel;
        string prompt = s.PolishSystemPrompt.Trim();
        PolishPromptSummary.Text = prompt.Length == 0 || prompt == AppSettings.DefaultPolishSystemPrompt ? "預設" : "已自訂";
        // 潤飾關閉時，文字模型不會被用到：設定變淡且不能改
        LlmBody.Opacity = s.PolishEnabled ? 1 : 0.45;
        LlmBody.IsEnabled = s.PolishEnabled;
        UpdatePipeline(s);
        UpdateEndpointPreview();
        UpdateMicrophoneWarning();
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
        if (TabGeneral.IsChecked != true) _recorder.StopRecording();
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
        _microphones = AudioDevices.Microphones().ToList();
        var selectedId = _services.State.Settings.MicrophoneDeviceId;
        var items = new List<string> { "系統預設" };
        items.AddRange(_microphones.Select(m => m.Name));
        bool missing = selectedId is not null && _microphones.All(m => m.Id != selectedId);
        if (missing) items.Add("（已中斷連線的裝置）");

        bool wasLoading = _loading;
        _loading = true;
        MicrophoneBox.ItemsSource = items;
        MicrophoneBox.SelectedIndex = selectedId is null ? 0
            : missing ? items.Count - 1
            : _microphones.FindIndex(m => m.Id == selectedId) + 1;
        _loading = wasLoading;

        MicrophoneStatus.Text = _microphones.Count == 0
            ? "找不到麥克風。"
            : missing ? "選擇的麥克風目前沒有連接，會改用系統預設。" : "口述時使用的麥克風。";
    }

    private void OnMicrophoneDropDown(object? sender, EventArgs e)
    {
        // 打開下拉時重新整理裝置清單（不改變選擇）
        var selected = MicrophoneBox.SelectedIndex;
        if (AudioDevices.Microphones().Count != _microphones.Count) LoadMicrophones();
        else MicrophoneBox.SelectedIndex = selected;
    }

    private void OnMicrophoneChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || MicrophoneBox.SelectedIndex < 0) return;
        int index = MicrophoneBox.SelectedIndex;
        if (index > _microphones.Count) return; // 已中斷連線的裝置
        string? id = index == 0 ? null : _microphones[index - 1].Id;
        _services.State.UpdateSettings(s => s with { MicrophoneDeviceId = id });
    }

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
        else if (toggle == MockToggle)
        {
            SaveServiceFields();
            _services.State.UpdateSettings(s => s with { SttUseMock = on });
        }
        else if (toggle == PromptToggle) _services.State.UpdateSettings(s => s with { SttSendDictionaryPrompt = on });
        else if (toggle == LlmMockToggle)
        {
            SaveLlmFields();
            _services.State.UpdateSettings(s => s with { LlmUseMock = on });
        }
        else if (toggle == PolishToggle) _services.State.UpdateSettings(s => s with { PolishEnabled = on });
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
        TestResult.Text = settings.SttUseMock ? "目前使用 Mock，不會連線…" : "連線中…";
        TestResult.Visibility = Visibility.Visible;
        try
        {
            var provider = AppCoordinator.CreateProvider(settings);
            var silence = new AudioPayload(new float[AudioRecorder.TargetSampleRate], AudioRecorder.TargetSampleRate);
            var text = await provider.TranscribeAsync(new TranscriptionRequest(silence, settings.Language));
            TestResult.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            TestResult.Text = settings.SttUseMock
                ? "Mock 正常。關閉 Mock 後才會連到伺服器。"
                : $"連線成功。{(string.IsNullOrWhiteSpace(text) ? "（靜音沒有回傳文字，這是正常的）" : $"回傳：{text}")}";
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

    /// <summary>服務頁上方的流程：顯示兩個模型的名稱；潤飾關閉時 ② 變成虛線框並標「略過」。</summary>
    private void UpdatePipeline(AppSettings s)
    {
        PipelineSttDetail.Text = $"{(s.SttUseMock ? "Mock" : s.SttModel)} · 把聲音轉成文字";
        PipelineLlmDetail.Text = $"{(s.LlmUseMock ? "Mock" : s.LlmModel)} · 潤飾文字";
        bool on = s.PolishEnabled;
        PipelineLlmFrame.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, on ? "ModelTwoBg" : "CardBg");
        PipelineLlmFrame.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, on ? "ModelTwoBorder" : "ModelOffBorder");
        PipelineLlmFrame.StrokeDashArray = on ? null : new System.Windows.Media.DoubleCollection { 4, 3 };
        PipelineLlmPill.SetResourceReference(Border.BackgroundProperty, on ? "ModelTwoPillBg" : "ModelOffPillBg");
        PipelineLlmPillText.SetResourceReference(TextBlock.ForegroundProperty, on ? "ModelTwoPillText" : "TextSecondary");
        PipelineLlmPillText.Text = on ? "開啟" : "略過";
        foreach (var (badge, text) in new[] { (PipelineLlmBadge, PipelineLlmBadgeText), (LlmSectionBadge, LlmSectionBadgeText) })
        {
            badge.SetResourceReference(Border.BackgroundProperty, on ? "ModelTwo" : "ToggleOff");
            text.SetResourceReference(TextBlock.ForegroundProperty, on ? "ModelTwoBadgeText" : "TextPrimary");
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
        LlmTestResult.Text = settings.LlmUseMock ? "目前使用 Mock，不會連線…" : "連線中…";
        LlmTestResult.Visibility = Visibility.Visible;
        try
        {
            var request = new ChatRequest(
                PolishPrompt.System(settings.EffectivePolishSystemPrompt, []),
                PolishPrompt.UserMessage("嗯那個測試一下"));
            var reply = await AppCoordinator.CreateLlmProvider(settings).CompleteAsync(request);
            LlmTestResult.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            var text = PolishPrompt.Clean(reply) ?? "（空白）";
            LlmTestResult.Text = settings.LlmUseMock
                ? $"Mock 正常：{text}。關閉 Mock 後才會連到伺服器。"
                : $"伺服器有回應：{text}";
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
