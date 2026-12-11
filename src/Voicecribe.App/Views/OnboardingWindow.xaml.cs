using System.Windows;
using Voicecribe.App.Audio;
using Voicecribe.App.Theme;

namespace Voicecribe.App.Views;

public partial class OnboardingWindow : Window
{
    private readonly AppServices _services;
    private int _step = 1;

    public OnboardingWindow(AppServices services)
    {
        _services = services;
        InitializeComponent();
        ThemeManager.Attach(this);

        var hotkey = services.State.Settings.PrimaryHotkeyName;
        IntroText.Text = $"在任何 App 裡按一下 {hotkey} 開始說話，再按一下結束，文字就會出現在游標的位置。口述時按 Esc 取消。";
        TryText.Text = $"點一下下面的輸入框，按一下 {hotkey}，說一句話，再按一下 {hotkey}。";
        MockNote.Text = services.State.Settings.SttUseMock
            ? "目前使用 Mock：會插入一句範例文字，不會真的辨識你說的話。伺服器準備好後，到「設定 → 服務」關閉 Mock。"
            : "";
        Activated += (_, _) => CheckMicrophone();
        CheckMicrophone();
        UpdateStep();
    }

    private void CheckMicrophone()
    {
        string before = MicIcon.Text;
        UpdateMicrophoneStatus();
        // 狀態變了（例如剛到隱私設定開啟權限）：圖示彈出一下
        if (IsLoaded && before.Length > 0 && before != MicIcon.Text) Motion.Pop(MicIcon, 0.7);
    }

    private void UpdateMicrophoneStatus()
    {
        bool blocked = MicrophonePermission.IsBlocked();
        int count = AudioDevices.Microphones().Count;
        if (blocked)
        {
            MicIcon.Text = "";
            MicIcon.SetResourceReference(ForegroundProperty, "Danger");
            MicStatus.Text = "麥克風被 Windows 隱私設定關閉了。請開啟「麥克風存取」以及「讓桌面應用程式存取您的麥克風」。";
        }
        else if (count == 0)
        {
            MicIcon.Text = "";
            MicIcon.SetResourceReference(ForegroundProperty, "Danger");
            MicStatus.Text = "找不到麥克風。請接上麥克風或耳機。";
        }
        else
        {
            MicIcon.Text = "";
            MicIcon.SetResourceReference(ForegroundProperty, "Accent");
            MicStatus.Text = $"可以使用（找到 {count} 個麥克風）。第一次口述時如果沒有聲音，請檢查隱私設定。";
        }
    }

    private void UpdateStep()
    {
        Step1.Visibility = _step == 1 ? Visibility.Visible : Visibility.Collapsed;
        Step2.Visibility = _step == 2 ? Visibility.Visible : Visibility.Collapsed;
        BackButton.Visibility = _step == 1 ? Visibility.Hidden : Visibility.Visible;
        NextButton.Content = _step == 2 ? "完成" : "下一步";
        StepText.Text = $"第 {_step} 步，共 2 步";
        if (_step == 2) Dispatcher.BeginInvoke(() => TryBox.Focus());
    }

    private void OnNext(object sender, RoutedEventArgs e)
    {
        if (_step == 1)
        {
            _step = 2;
            UpdateStep();
            return;
        }
        _services.State.UpdateSettings(s => s with { OnboardingCompleted = true });
        Close();
    }

    private void OnBack(object sender, RoutedEventArgs e)
    {
        _step = 1;
        UpdateStep();
    }

    private void OnOpenPrivacy(object sender, RoutedEventArgs e) => MicrophonePermission.OpenSettings();

    private void OnRecheck(object sender, RoutedEventArgs e) => CheckMicrophone();
}
