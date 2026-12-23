using System.IO;
using Voicecribe.Core.Store;

namespace Voicecribe.App;

/// <summary>紀錄檔：錯誤和每次口述各階段花的時間，寫在 %APPDATA%\Voicecribe\logs\voicecribe.log。</summary>
public static class Log
{
    private static readonly object Lock = new();
    private const long MaxSize = 1_000_000;

    public static string FilePath { get; } = Path.Combine(AppPaths.DataDirectory(), "logs", "voicecribe.log");

    public static void Info(string message) => Write("INFO", message, null);

    public static void Error(string message, Exception? ex = null) => Write("ERROR", message, ex);

    private static void Write(string level, string message, Exception? ex)
    {
        try
        {
            lock (Lock)
            {
                Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
                var info = new FileInfo(FilePath);
                if (info.Exists && info.Length > MaxSize)
                    File.Move(FilePath, FilePath + ".old", overwrite: true);
                File.AppendAllText(FilePath,
                    $"{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss.fff zzz} [{level}] {message}{(ex is null ? "" : Environment.NewLine + ex)}{Environment.NewLine}");
            }
        }
        catch
        {
        }
    }
}
