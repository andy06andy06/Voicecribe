using System.Windows;
using Voicecribe.App.Audio;
using Voicecribe.App.Theme;

namespace Voicecribe.App.Views;

public partial class OnboardingWindow : Window
{
    private readonly AppServices _services;

    public OnboardingWindow(AppServices services)
    {
        _services = services;
        InitializeComponent();
        ThemeManager.Attach(this);

        IntroText.Text = "允許使用麥克風後，就能在任何 App 裡用說的打字。";
        Activated += (_, _) => CheckMicrophone();
        CheckMicrophone();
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

    /// <summary>結束引導；關閉後會打開主視窗。</summary>
    private void Finish()
    {
        _services.State.UpdateSettings(s => s with { OnboardingCompleted = true });
        Close();
    }

    private void OnFinish(object sender, RoutedEventArgs e) => Finish();

    /// <summary>結束引導，打開設定的「服務」分頁。</summary>
    private void OnOpenServiceSettings(object sender, RoutedEventArgs e)
    {
        Finish();
        _services.ShowSettings(_services.Main, "service");
    }

    private void OnOpenPrivacy(object sender, RoutedEventArgs e) => MicrophonePermission.OpenSettings();

    private void OnRecheck(object sender, RoutedEventArgs e) => CheckMicrophone();
}
