namespace Voicecribe.Core.Hotkeys;

/// <summary>按鍵事件交給 <see cref="HotkeyMatcher"/> 後的處理結果。</summary>
/// <param name="Trigger">觸發聽寫（開始或結束錄音）。</param>
/// <param name="Consume">吃掉這個事件，不傳給前景 App。</param>
/// <param name="SuppressMenu">
/// 這是 Alt 或 Win 的放開事件，而且這次按壓是快捷鍵：呼叫端要先送出一個無作用的按鍵再放開，
/// 避免 Windows 打開選單列或開始功能表。
/// </param>
public readonly record struct HotkeyAction(bool Trigger, bool Consume, bool SuppressMenu)
{
    public static readonly HotkeyAction None = new(false, false, false);
}

/// <summary>
/// 快捷鍵比對的狀態機（純邏輯，方便測試）。輸入低階鍵盤 hook 的按下／放開事件（虛擬按鍵碼）。
/// <list type="bullet">
/// <item>只有修飾鍵的組合：所有修飾鍵都放開時，如果這次按過的修飾鍵剛好等於組合、中間沒有按其他鍵、
/// 而且按住時間不超過 <see cref="MaxTapDuration"/>，就觸發。所以單按 Right Alt 會觸發，Right Alt + 其他鍵不會。</item>
/// <item>有一般鍵的組合：按下那個鍵時，如果按住的修飾鍵完全相同，就觸發，並吃掉這個按鍵（含重複與放開）。</item>
/// </list>
/// </summary>
public sealed class HotkeyMatcher
{
    private readonly HashSet<ModifierKey> _held = [];
    private readonly HashSet<ModifierKey> _peak = [];
    private readonly HashSet<int> _consumedKeys = [];
    private double _pressStart;
    private bool _otherKeyUsed;

    public HotkeyMatcher(IEnumerable<HotkeyCombo>? combos = null, double maxTapDuration = 1.0)
    {
        Combos = (combos ?? [HotkeyCombo.RightAlt]).ToList();
        MaxTapDuration = maxTapDuration;
    }

    public IReadOnlyList<HotkeyCombo> Combos { get; set; }

    /// <summary>只有修飾鍵的組合，按住超過這個秒數就不算「按一下」。</summary>
    public double MaxTapDuration { get; set; }

    public IReadOnlyCollection<ModifierKey> Held => _held;

    public void Reset()
    {
        _held.Clear();
        _peak.Clear();
        _consumedKeys.Clear();
        _otherKeyUsed = false;
    }

    /// <summary>
    /// 拿掉其實已經放開的修飾鍵。鎖定電腦（Win + L）、UAC 視窗或以系統管理員身分執行的視窗在前景時，
    /// 放開按鍵的事件不會送到 hook；不處理的話會一直以為修飾鍵還按著，之後的快捷鍵都不會觸發。
    /// </summary>
    /// <param name="isDown">這個修飾鍵現在是否真的按著。</param>
    /// <returns>有拿掉任何修飾鍵時回傳 true。</returns>
    public bool SyncHeld(Func<ModifierKey, bool> isDown) => _held.RemoveWhere(m => !isDown(m)) > 0;

    /// <summary>按住修飾鍵時用了滑鼠（例如 Ctrl + 點連結）：這次按壓不算「單按一下」。</summary>
    public void NoteOtherInput()
    {
        if (_held.Count > 0) _otherKeyUsed = true;
    }

    /// <param name="vk">虛擬按鍵碼。</param>
    /// <param name="isRepeat">按住不放產生的重複事件。</param>
    /// <param name="time">事件時間（秒，單調遞增即可）。</param>
    public HotkeyAction KeyDown(int vk, bool isRepeat, double time)
    {
        if (ModifierKeys.FromVirtualKey(vk) is ModifierKey modifier)
        {
            if (_held.Contains(modifier)) return HotkeyAction.None; // 修飾鍵的自動重複
            if (_held.Count == 0)
            {
                // 新的一次按壓開始
                _pressStart = time;
                _peak.Clear();
                _otherKeyUsed = false;
            }
            _held.Add(modifier);
            _peak.Add(modifier);
            return HotkeyAction.None;
        }

        if (_consumedKeys.Contains(vk)) return new HotkeyAction(false, true, false);

        if (!isRepeat && Combos.Any(c => c.KeyCode == vk && c.Modifiers.Count == _held.Count && c.Modifiers.All(_held.Contains)))
        {
            _consumedKeys.Add(vk);
            _otherKeyUsed = true;
            return new HotkeyAction(true, true, false);
        }

        if (_held.Count > 0) _otherKeyUsed = true;
        return HotkeyAction.None;
    }

    public HotkeyAction KeyUp(int vk, double time)
    {
        if (ModifierKeys.FromVirtualKey(vk) is ModifierKey modifier)
        {
            if (!_held.Remove(modifier)) return HotkeyAction.None;

            // 這次按過的修飾鍵剛好是某個組合，而且沒有按過其他鍵、沒有超時
            bool matches = IsTapCandidate(time) && Combos.Any(c => c.IsModifierOnly && SameSet(c.Modifiers, _peak));
            bool suppressMenu = matches && modifier.ActivatesMenuOnRelease();

            if (_held.Count > 0)
            {
                // 還有其他修飾鍵按著；觸發要等全部放開
                return new HotkeyAction(false, suppressMenu, suppressMenu);
            }

            _peak.Clear();
            return new HotkeyAction(matches, suppressMenu, suppressMenu);
        }

        if (_consumedKeys.Remove(vk)) return new HotkeyAction(false, true, false);
        return HotkeyAction.None;
    }

    private bool IsTapCandidate(double time) => !_otherKeyUsed && time - _pressStart <= MaxTapDuration;

    private static bool SameSet(IReadOnlyList<ModifierKey> combo, HashSet<ModifierKey> pressed) =>
        combo.Count == pressed.Count && combo.All(pressed.Contains);
}
