using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows.Threading;
using Voicecribe.App.Native;
using Voicecribe.Core.Hotkeys;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Hotkeys;

/// <summary>
/// 全域鍵盤 hook（WH_KEYBOARD_LL）。在 UI 執行緒建立；hook 本身跑在自己的執行緒和訊息迴圈上，
/// 這樣 UI 忙碌時也不會拖慢全系統的鍵盤，或讓 Windows 因為逾時把 hook 移除。
/// 事件都用 BeginInvoke 丟回 UI 執行緒。
/// </summary>
public sealed class KeyboardHook : IDisposable
{
    private const int VK_ESCAPE = 0x1B;
    private const int VK_LCONTROL = 0xA2;
    /// <summary>沒有對應功能的按鍵，用來讓系統認為 Alt／Win 中間有按過其他鍵，放開時就不會打開選單列或開始功能表。</summary>
    private const ushort VK_MASK = 0xE8;
    /// <summary>AltGr 會先送出一個掃描碼 0x21D 的假 Left Ctrl。</summary>
    private const uint AltGrFakeCtrlScanCode = 0x21D;
    /// <summary>左、右、中、X1、X2 鍵。</summary>
    private static readonly int[] MouseButtons = [0x01, 0x02, 0x04, 0x05, 0x06];

    private readonly Dispatcher _dispatcher;
    private readonly LowLevelKeyboardProc _proc; // 要存著，避免被 GC 回收
    private readonly HashSet<int> _down = [];
    private readonly object _matcherLock = new();
    private IntPtr _hook;
    private Thread? _thread;
    private uint _threadId;
    private bool _escapeConsumed;

    public KeyboardHook(IEnumerable<HotkeyCombo> combos, IEnumerable<HotkeyCombo>? askCombos = null)
    {
        _dispatcher = Dispatcher.CurrentDispatcher;
        Matcher = new HotkeyMatcher(combos);
        AskMatcher = new HotkeyMatcher(askCombos ?? [HotkeyCombo.DefaultAsk]);
        _proc = Callback;
    }

    private HotkeyMatcher Matcher { get; }

    /// <summary>直接問的快捷鍵。和口述的分開判斷：按 Right Ctrl + Right Alt 時，口述的 Right Alt 不會觸發（按過的鍵不同）。</summary>
    private HotkeyMatcher AskMatcher { get; }

    /// <summary>按下口述快捷鍵。</summary>
    public event Action? Triggered;

    /// <summary>按下直接問快捷鍵。</summary>
    public event Action? AskTriggered;

    /// <summary>按下 Esc，而且 <see cref="ShouldConsumeEscape"/> 回傳 true。</summary>
    public event Action? EscapePressed;

    /// <summary>在 hook 執行緒上呼叫（要很快、不能碰 UI）：要不要攔下 Esc。</summary>
    public Func<bool>? ShouldConsumeEscape { get; set; }

    /// <summary>
    /// 錄製快捷鍵模式：所有按鍵都交給這個 handler，並且不讓其他程式收到。
    /// 參數：virtual-key、是否按下。在 UI 執行緒上呼叫。
    /// </summary>
    public Action<int, bool>? CaptureHandler { get; set; }

    public bool IsInstalled => _hook != IntPtr.Zero;

    /// <summary>只給自我檢查用：處理 SendInput 送出的按鍵（平常會忽略）。</summary>
    internal bool AcceptInjectedForTesting { get; set; }

    /// <summary>啟動 hook 執行緒並安裝 hook；失敗時丟出例外。</summary>
    public void Install()
    {
        if (_thread is not null) return;
        var ready = new ManualResetEventSlim();
        Exception? error = null;
        _thread = new Thread(() =>
        {
            _threadId = GetCurrentThreadId();
            _hook = SetWindowsHookEx(WH_KEYBOARD_LL, _proc, GetModuleHandle(null), 0);
            if (_hook == IntPtr.Zero)
                error = new Win32Exception(Marshal.GetLastWin32Error(), "無法安裝鍵盤 hook");
            ready.Set();
            if (_hook == IntPtr.Zero) return;

            while (GetMessage(out var msg, IntPtr.Zero, 0, 0) > 0)
            {
                // 只需要讓訊息迴圈轉動，hook callback 由系統呼叫
            }
            UnhookWindowsHookEx(_hook);
            _hook = IntPtr.Zero;
        })
        {
            IsBackground = true,
            Name = "Voicecribe.KeyboardHook",
            Priority = ThreadPriority.AboveNormal,
        };
        _thread.Start();
        ready.Wait(TimeSpan.FromSeconds(5));
        if (error is not null)
        {
            _thread = null;
            throw error;
        }
    }

    public void UpdateCombos(IEnumerable<HotkeyCombo> combos)
    {
        var list = combos.ToList();
        lock (_matcherLock)
        {
            Matcher.Combos = list;
            Matcher.Reset();
        }
    }

    public void UpdateAskCombos(IEnumerable<HotkeyCombo> combos)
    {
        var list = combos.ToList();
        lock (_matcherLock)
        {
            AskMatcher.Combos = list;
            AskMatcher.Reset();
        }
    }

    public void ResetMatcher()
    {
        lock (_matcherLock)
        {
            Matcher.Reset();
            AskMatcher.Reset();
        }
    }

    public void Dispose()
    {
        if (_thread is not null && _threadId != 0)
        {
            PostThreadMessage(_threadId, WM_QUIT, UIntPtr.Zero, IntPtr.Zero);
            _thread.Join(TimeSpan.FromSeconds(1));
        }
        _thread = null;
    }

    private IntPtr Callback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode < 0) return CallNextHookEx(_hook, nCode, wParam, lParam);
        try
        {
            if (Handle((int)wParam, Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(lParam)))
                return 1;
        }
        catch
        {
            // hook 裡不能讓例外往外丟
        }
        return CallNextHookEx(_hook, nCode, wParam, lParam);
    }

    /// <returns>true 表示攔下這個按鍵。</returns>
    private bool Handle(int message, KBDLLHOOKSTRUCT info)
    {
        // 自己或其他程式用 SendInput 送出的按鍵（包含我們貼上用的 Ctrl+V）不處理
        if ((info.flags & LLKHF_INJECTED) != 0 && (!AcceptInjectedForTesting || info.vkCode == VK_MASK)) return false;

        int vk = (int)info.vkCode;
        if (vk == VK_LCONTROL && info.scanCode == AltGrFakeCtrlScanCode) return false;

        bool isDown = message is WM_KEYDOWN or WM_SYSKEYDOWN;
        bool isUp = message is WM_KEYUP or WM_SYSKEYUP;
        if (!isDown && !isUp) return false;

        bool isRepeat = false;
        if (isDown)
        {
            isRepeat = !_down.Add(vk);
        }
        else
        {
            _down.Remove(vk);
        }

        if (CaptureHandler is { } capture)
        {
            if (!isRepeat) _dispatcher.BeginInvoke(capture, vk, isDown);
            return true;
        }

        if (vk == VK_ESCAPE)
        {
            if (isDown && !isRepeat)
            {
                _escapeConsumed = ShouldConsumeEscape?.Invoke() == true;
                if (_escapeConsumed)
                {
                    _dispatcher.BeginInvoke(() => EscapePressed?.Invoke());
                    return true;
                }
            }
            else if (_escapeConsumed)
            {
                if (isUp) _escapeConsumed = false;
                return true;
            }
        }

        double time = info.time / 1000.0;
        HotkeyAction action, askAction;
        lock (_matcherLock)
        {
            if (isDown) DropStaleModifiers();
            if (ModifierKeys.FromVirtualKey(vk) is not null && !isRepeat && MouseUsedSinceLastCheck())
            {
                Matcher.NoteOtherInput();
                AskMatcher.NoteOtherInput();
            }
            action = isDown ? Matcher.KeyDown(vk, isRepeat, time) : Matcher.KeyUp(vk, time);
            askAction = isDown ? AskMatcher.KeyDown(vk, isRepeat, time) : AskMatcher.KeyUp(vk, time);
        }

        bool isModifier = ModifierKeys.FromVirtualKey(vk) is not null;
        bool anyTrigger = action.Trigger || askAction.Trigger;
        if (action.SuppressMenu || askAction.SuppressMenu || (anyTrigger && !isModifier))
        {
            // 先送出一個沒作用的按鍵，Alt／Win 放開時就不會打開選單列或開始功能表
            SendMaskKey();
        }
        if (action.Trigger)
            _dispatcher.BeginInvoke(() => Triggered?.Invoke());
        if (askAction.Trigger)
            _dispatcher.BeginInvoke(() => AskTriggered?.Invoke());

        // 修飾鍵不能攔，否則系統會以為它一直按著
        return (action.Consume || askAction.Consume) && !isModifier;
    }

    /// <summary>
    /// 拿掉系統回報沒有按著、我們卻以為還按著的修飾鍵。鎖定電腦（Win + L）、UAC 或以系統管理員身分執行的視窗在前景時，
    /// hook 收不到放開事件。callback 執行時，正在處理的這個按鍵還沒算進 GetAsyncKeyState，其他按鍵的狀態是準的。
    /// </summary>
    private void DropStaleModifiers()
    {
        static bool IsDown(ModifierKey key) => (GetAsyncKeyState(key.VirtualKey()) & 0x8000) != 0;
        bool dropped = Matcher.SyncHeld(IsDown);
        dropped |= AskMatcher.SyncHeld(IsDown);
        // 同一段時間按下的其他鍵（例如 Win + L 的 L）也沒收到放開，不然下次按會被當成按住不放的重複事件
        if (dropped) _down.Clear();
    }

    /// <summary>
    /// 上次檢查之後有沒有按過滑鼠鍵（最低位元），或正按著（最高位元）。
    /// 每個修飾鍵事件都檢查一次，所以放開時只會看到按住期間的點擊。
    /// </summary>
    private static bool MouseUsedSinceLastCheck()
    {
        bool used = false;
        foreach (int button in MouseButtons) used |= GetAsyncKeyState(button) != 0; // 每個都要讀，才會清掉「按過」的記號
        return used;
    }

    private static void SendMaskKey()
    {
        INPUT[] inputs = [KeyInput(VK_MASK, up: false), KeyInput(VK_MASK, up: true)];
        SendInput((uint)inputs.Length, inputs, INPUT.Size);
    }
}
