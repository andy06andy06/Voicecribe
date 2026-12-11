using System.Diagnostics;
using System.IO;
using Voicecribe.App.Native;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Context;

/// <summary>口述開始時的前景 App。</summary>
public sealed record ForegroundAppInfo(IntPtr Window, uint ProcessId, string? ProcessName, string? DisplayName, bool IsElevated)
{
    public static readonly ForegroundAppInfo None = new(IntPtr.Zero, 0, null, null, false);
}

public static class ForegroundApp
{
    private static readonly Lazy<bool> SelfElevated = new(() => IsProcessElevated((uint)Environment.ProcessId));

    public static bool IsSelfElevated => SelfElevated.Value;

    public static ForegroundAppInfo Capture()
    {
        try
        {
            var hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero) return ForegroundAppInfo.None;
            GetWindowThreadProcessId(hwnd, out uint pid);
            if (pid == 0) return ForegroundAppInfo.None with { Window = hwnd };

            string? path = ProcessPath(pid);
            string? processName = path is not null ? Path.GetFileName(path) : SafeProcessName(pid);
            string? display = null;
            if (path is not null)
            {
                try
                {
                    var info = FileVersionInfo.GetVersionInfo(path);
                    display = string.IsNullOrWhiteSpace(info.FileDescription) ? null : info.FileDescription.Trim();
                }
                catch
                {
                }
            }
            display ??= processName is not null ? Path.GetFileNameWithoutExtension(processName) : null;
            return new ForegroundAppInfo(hwnd, pid, processName?.ToLowerInvariant(), display, IsProcessElevated(pid));
        }
        catch
        {
            return ForegroundAppInfo.None;
        }
    }

    /// <summary>目標視窗以系統管理員身分執行、我們沒有時，SendInput 會被 UIPI 擋下。</summary>
    public static bool InputBlockedByElevation(ForegroundAppInfo app) => app.IsElevated && !IsSelfElevated;

    private static string? SafeProcessName(uint pid)
    {
        try
        {
            using var process = Process.GetProcessById((int)pid);
            return process.ProcessName + ".exe";
        }
        catch
        {
            return null;
        }
    }

    private static string? ProcessPath(uint pid)
    {
        var handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
        if (handle == IntPtr.Zero) return null;
        try
        {
            var buffer = new char[1024];
            uint size = (uint)buffer.Length;
            return QueryFullProcessImageName(handle, 0, buffer, ref size) ? new string(buffer, 0, (int)size) : null;
        }
        finally
        {
            CloseHandle(handle);
        }
    }

    private static bool IsProcessElevated(uint pid)
    {
        var handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
        if (handle == IntPtr.Zero) return false; // 不知道就當作沒有，照樣嘗試貼上
        try
        {
            if (!OpenProcessToken(handle, TOKEN_QUERY, out var token)) return false;
            try
            {
                return GetTokenInformation(token, TokenElevation, out int elevated, sizeof(int), out _) && elevated != 0;
            }
            finally
            {
                CloseHandle(token);
            }
        }
        finally
        {
            CloseHandle(handle);
        }
    }
}
