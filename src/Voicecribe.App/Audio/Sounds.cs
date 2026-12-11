using System.IO;
using NAudio.CoreAudioApi;
using NAudio.Wave;
using Voicecribe.Core.Audio;

namespace Voicecribe.App.Audio;

/// <summary>開始與結束口述的提示音。</summary>
public static class Sounds
{
    private static readonly Lazy<byte[]> StartWav = new(ToneGenerator.Start);
    private static readonly Lazy<byte[]> StopWav = new(ToneGenerator.Stop);

    /// <summary>提示音長度，靜音前要先等它播完。</summary>
    public static readonly TimeSpan Length = TimeSpan.FromMilliseconds(180);

    public static void PlayStart() => Play(StartWav.Value);

    public static void PlayStop() => Play(StopWav.Value);

    private static void Play(byte[] wav)
    {
        try
        {
            var reader = new WaveFileReader(new MemoryStream(wav, writable: false));
            var output = new WasapiOut(AudioClientShareMode.Shared, 60);
            output.PlaybackStopped += (_, _) =>
            {
                output.Dispose();
                reader.Dispose();
            };
            output.Init(reader);
            output.Play();
        }
        catch
        {
            // 沒有播放裝置時不處理
        }
    }
}
