using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Streams;

namespace Voicecribe.App.Platform;

/// <summary>
/// 開啟 Windows 內建的分享視窗（郵件、附近分享、其他 App），分享一張 PNG。
/// 桌面程式要透過 IDataTransferManagerInterop 取得視窗的 DataTransferManager。
/// </summary>
public static class ShareUi
{
    [ComImport]
    [Guid("3A3DCD6C-3EAB-43DC-BCDE-45671CE800C8")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDataTransferManagerInterop
    {
        IntPtr GetForWindow([In] IntPtr appWindow, [In] ref Guid riid);
        void ShowShareUIForWindow(IntPtr appWindow);
    }

    /// <summary>DataTransferManager 的介面 ID。</summary>
    private static readonly Guid DataTransferManagerIid = new(0xa5caee9b, 0x8708, 0x49d1, 0x8d, 0x36, 0x67, 0xd2, 0x5a, 0x8d, 0xa0, 0x0c);

    /// <summary>已經掛上 DataRequested 的視窗（每個視窗只掛一次）。</summary>
    private static readonly HashSet<IntPtr> Registered = [];

    private static string? _path;
    private static string _title = "";

    /// <summary>開啟分享視窗。這台電腦不支援時回傳 false。</summary>
    public static bool Show(Window owner, string pngPath, string title)
    {
        var hwnd = new WindowInteropHelper(owner).Handle;
        if (hwnd == IntPtr.Zero) return false;
        try
        {
            _path = pngPath;
            _title = title;
            var interop = DataTransferManager.As<IDataTransferManagerInterop>();
            if (Registered.Add(hwnd))
            {
                var iid = DataTransferManagerIid;
                var pointer = interop.GetForWindow(hwnd, ref iid);
                var manager = WinRT.MarshalInterface<DataTransferManager>.FromAbi(pointer);
                manager.DataRequested += OnDataRequested;
            }
            interop.ShowShareUIForWindow(hwnd);
            return true;
        }
        catch (Exception ex)
        {
            Log.Error("開啟分享視窗失敗", ex);
            Registered.Remove(hwnd);
            return false;
        }
    }

    private static async void OnDataRequested(DataTransferManager sender, DataRequestedEventArgs args)
    {
        var deferral = args.Request.GetDeferral();
        try
        {
            if (_path is null) return;
            var file = await StorageFile.GetFileFromPathAsync(_path);
            args.Request.Data.Properties.Title = _title;
            args.Request.Data.SetBitmap(RandomAccessStreamReference.CreateFromFile(file));
            args.Request.Data.SetStorageItems([file]);
        }
        catch (Exception ex)
        {
            Log.Error("準備分享內容失敗", ex);
            args.Request.FailWithDisplayText("無法分享這張圖片。");
        }
        finally
        {
            deferral.Complete();
        }
    }
}
