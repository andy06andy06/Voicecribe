namespace Voicecribe.Core.Audio;

/// <summary>判斷麥克風是不是虛擬裝置（會議軟體、混音軟體、串流工具建立的輸入）。</summary>
public static class MicrophoneFilter
{
    private static readonly string[] VirtualMarkers =
    [
        "virtual", "cable output", "cable input", "vb-audio", "voicemeeter", "blackhole", "soundflower",
        "zoom audio", "microsoft teams", "nvidia broadcast", "krisp", "steam streaming", "wave link",
        "loopback", "stereo mix", "混音", "camo",
    ];

    public static bool IsVirtual(string name)
    {
        if (string.IsNullOrWhiteSpace(name)) return false;
        var lower = name.ToLowerInvariant();
        return VirtualMarkers.Any(m => lower.Contains(m, StringComparison.Ordinal));
    }
}
