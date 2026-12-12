using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Microsoft.Win32;
using Voicecribe.App.Native;
using Voicecribe.Core.Context;
using Voicecribe.Core.Models;

namespace Voicecribe.App.Theme;

/// <summary>淺色／深色主題切換。顏色都是 DynamicResource，換掉字典就會即時更新。</summary>
public static class ThemeManager
{
    private static readonly Uri LightUri = new("pack://application:,,,/Voicecribe;component/Theme/Light.xaml");
    private static readonly Uri DarkUri = new("pack://application:,,,/Voicecribe;component/Theme/Dark.xaml");
    private static readonly Uri StylesUri = new("pack://application:,,,/Voicecribe;component/Theme/Styles.xaml");

    private static AppearanceMode _mode = AppearanceMode.System;
    private static bool _listening;

    public static bool IsDark { get; private set; }

    /// <summary>新建一份淺色或深色的顏色字典（分享圖片固定用深色，放在圖片的根元素上）。</summary>
    public static ResourceDictionary CreateColors(bool dark) => new() { Source = dark ? DarkUri : LightUri };

    public static event Action? Changed;

    public static void Initialize(AppearanceMode mode)
    {
        var dictionaries = Application.Current.Resources.MergedDictionaries;
        if (dictionaries.Count < 2)
        {
            // App.xaml 已經放了淺色主題與樣式；這裡只是保險
            dictionaries.Clear();
            dictionaries.Add(new ResourceDictionary { Source = LightUri });
            dictionaries.Add(new ResourceDictionary { Source = StylesUri });
        }
        Apply(mode);

        if (!_listening)
        {
            _listening = true;
            SystemEvents.UserPreferenceChanged += (_, e) =>
            {
                if (e.Category is UserPreferenceCategory.General or UserPreferenceCategory.Color && _mode == AppearanceMode.System)
                    Application.Current?.Dispatcher.BeginInvoke(() => Apply(_mode));
            };
        }
    }

    public static void Apply(AppearanceMode mode)
    {
        _mode = mode;
        bool dark = mode switch
        {
            AppearanceMode.Dark => true,
            AppearanceMode.Light => false,
            _ => SystemUsesDarkTheme(),
        };
        var dictionaries = Application.Current.Resources.MergedDictionaries;
        if (dictionaries.Count == 0) return;
        var wanted = dark ? DarkUri : LightUri;
        if (dictionaries[0].Source is not { } current || !current.OriginalString.EndsWith(dark ? "Dark.xaml" : "Light.xaml", StringComparison.OrdinalIgnoreCase))
            dictionaries[0] = new ResourceDictionary { Source = wanted };
        IsDark = dark;

        foreach (Window window in Application.Current.Windows)
            ApplyTitleBar(window);
        Changed?.Invoke();
    }

    public static bool SystemUsesDarkTheme()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return key?.GetValue("AppsUseLightTheme") is int value && value == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>讓視窗標題列跟著深色／淺色。視窗建立後（SourceInitialized）呼叫。</summary>
    public static void ApplyTitleBar(Window window)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd == IntPtr.Zero) return;
        int value = IsDark ? 1 : 0;
        if (NativeMethods.DwmSetWindowAttribute(hwnd, NativeMethods.DWMWA_USE_IMMERSIVE_DARK_MODE, ref value, sizeof(int)) != 0)
            NativeMethods.DwmSetWindowAttribute(hwnd, NativeMethods.DWMWA_USE_IMMERSIVE_DARK_MODE_OLD, ref value, sizeof(int));
    }

    /// <summary>讓視窗建立時自動套用標題列顏色。</summary>
    public static void Attach(Window window)
    {
        window.SourceInitialized += (_, _) => ApplyTitleBar(window);
    }

    public static Brush Brush(string key) =>
        Application.Current.TryFindResource(key) as Brush ?? Brushes.Gray;

    /// <summary>使用情境的顏色：依類別固定，不依排名。</summary>
    public static string CategoryBrushKey(AppCategory category) => category switch
    {
        AppCategory.Email => "Series1",
        AppCategory.Chat => "Series2",
        AppCategory.Document => "Series3",
        AppCategory.Presentation => "Series4",
        AppCategory.Development => "Series5",
        AppCategory.AiAssistant => "Series6",
        AppCategory.Browser => "Series7",
        _ => "SeriesOther",
    };
}
