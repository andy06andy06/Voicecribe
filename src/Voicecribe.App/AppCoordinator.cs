using System.Windows;
using System.Windows.Threading;
using Voicecribe.App.Audio;
using Voicecribe.App.Context;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Insert;
using Voicecribe.App.Overlay;
using Voicecribe.Core.Audio;
using Voicecribe.Core.Llm;
using Voicecribe.Core.Models;
using Voicecribe.Core.Stt;
using Voicecribe.Core.Text;

namespace Voicecribe.App;

public enum DictationState
{
    Idle,
    Recording,
    Processing,
}

/// <summary>口述流程：快捷鍵 → 錄音 → 轉文字 → 插入或顯示複製卡片。只在 UI 執行緒上使用。</summary>
public sealed class AppCoordinator : IDisposable
{
    /// <summary>短於這個長度的錄音當作誤觸。</summary>
    private static readonly TimeSpan MinimumRecording = TimeSpan.FromMilliseconds(300);
    /// <summary>潤飾超過這個時間沒回應就改插入原文。</summary>
    private static readonly TimeSpan PolishTimeout = TimeSpan.FromSeconds(15);

    private readonly AppState _state;
    private readonly KeyboardHook _hook;
    private readonly OverlayWindow _overlay;
    private readonly AudioRecorder _recorder = new();
    private readonly SystemAudioMuter _muter = new();
    private readonly DispatcherTimer _maxDurationTimer = new();
    private CancellationTokenSource? _processing;
    private ForegroundAppInfo _target = ForegroundAppInfo.None;
    private DateTime _recordingStarted;
    private PendingDictation? _undoable;
    private int _session;

    private sealed record PendingDictation(AudioPayload Audio, ForegroundAppInfo Target);

    public AppCoordinator(AppState state, KeyboardHook hook, OverlayWindow overlay)
    {
        _state = state;
        _hook = hook;
        _overlay = overlay;

        _hook.Triggered += Toggle;
        _hook.EscapePressed += Cancel;
        _hook.ShouldConsumeEscape = () => State != DictationState.Idle;

        _overlay.CancelRequested += Cancel;
        _overlay.DoneRequested += () =>
        {
            if (State == DictationState.Recording) _ = FinishAsync();
        };

        _recorder.LevelChanged += level => _overlay.SetLevel(level);
        _recorder.Failed += ex => Application.Current.Dispatcher.BeginInvoke(() => OnRecorderFailed(ex));

        _maxDurationTimer.Tick += (_, _) =>
        {
            _maxDurationTimer.Stop();
            if (State == DictationState.Recording) _ = FinishAsync();
        };
    }

    private volatile DictationState _stateValue = DictationState.Idle;

    /// <summary>目前狀態。鍵盤 hook 執行緒也會讀取。</summary>
    public DictationState State
    {
        get => _stateValue;
        private set => _stateValue = value;
    }

    public event Action<DictationState>? StateChanged;

    /// <summary>最後一次轉錄的文字（給「複製最後的轉錄」）。</summary>
    public string? LastTranscript => _state.History.FirstOrDefault()?.Text;

    public void Toggle()
    {
        switch (State)
        {
            case DictationState.Idle:
                Start();
                break;
            case DictationState.Recording:
                _ = FinishAsync();
                break;
            case DictationState.Processing:
                break; // 處理中忽略
        }
    }

    public void Start()
    {
        if (State != DictationState.Idle) return;
        var settings = _state.Settings;
        _undoable = null;
        _target = ForegroundApp.Capture();

        if (MicrophonePermission.IsBlocked())
        {
            _overlay.ShowToast(ToastKind.Error, "麥克風被 Windows 隱私設定關閉了。", "開啟設定", MicrophonePermission.OpenSettings);
            return;
        }

        try
        {
            _recorder.Start(settings.MicrophoneDeviceId);
        }
        catch (Exception ex)
        {
            Log.Error("無法開始錄音", ex);
            _overlay.ShowToast(ToastKind.Error, ex is InvalidOperationException ? ex.Message : "無法開始錄音，請確認麥克風。");
            return;
        }

        _session++;
        _recordingStarted = DateTime.UtcNow;
        SetState(DictationState.Recording);
        _overlay.ShowListening();

        if (settings.InteractionSounds) Sounds.PlayStart();
        if (settings.MuteWhileDictating)
        {
            int session = _session;
            var delay = settings.InteractionSounds ? Sounds.Length : TimeSpan.Zero;
            _ = Task.Delay(delay).ContinueWith(_ =>
            {
                if (State == DictationState.Recording && session == _session) _muter.Mute();
            }, TaskScheduler.FromCurrentSynchronizationContext());
        }

        _maxDurationTimer.Interval = TimeSpan.FromSeconds(settings.MaxRecordingSeconds);
        _maxDurationTimer.Start();
    }

    public async Task FinishAsync()
    {
        if (State != DictationState.Recording) return;
        _maxDurationTimer.Stop();
        SetState(DictationState.Processing);
        _overlay.ShowThinking();

        AudioPayload audio;
        try
        {
            audio = await _recorder.StopAsync();
        }
        catch (Exception ex)
        {
            Log.Error("停止錄音失敗", ex);
            EndWithError("錄音失敗，請再試一次。");
            return;
        }
        finally
        {
            _muter.Restore();
        }
        if (_state.Settings.InteractionSounds) Sounds.PlayStop();

        if (DateTime.UtcNow - _recordingStarted < MinimumRecording || audio.Duration < MinimumRecording.TotalSeconds)
        {
            SetState(DictationState.Idle);
            _overlay.HideOverlay();
            return;
        }

        await ProcessAsync(new PendingDictation(audio, _target));
    }

    /// <summary>Esc 或 ✕：取消錄音或轉錄，可以在 4 秒內撤銷。</summary>
    public async void Cancel()
    {
        switch (State)
        {
            case DictationState.Recording:
            {
                _maxDurationTimer.Stop();
                SetState(DictationState.Processing); // 避免取消途中又被觸發
                AudioPayload? audio = null;
                try
                {
                    audio = await _recorder.StopAsync();
                }
                catch (Exception ex)
                {
                    Log.Error("取消時停止錄音失敗", ex);
                }
                _muter.Restore();
                SetState(DictationState.Idle);
                ShowCancelled(audio is { Duration: > 0.3 } ? new PendingDictation(audio, _target) : null);
                break;
            }
            case DictationState.Processing:
                _processing?.Cancel();
                break;
        }
    }

    /// <summary>複製最後一筆轉錄到剪貼簿。</summary>
    public async void CopyLastTranscript()
    {
        var text = LastTranscript;
        if (string.IsNullOrEmpty(text))
        {
            _overlay.ShowToast(ToastKind.Info, "還沒有任何轉錄。");
            return;
        }
        bool ok = await TextInserter.CopyAsync(text);
        _overlay.ShowToast(ok ? ToastKind.Info : ToastKind.Error, ok ? "已複製最後的轉錄。" : "無法存取剪貼簿，請再試一次。");
    }

    public void Dispose()
    {
        _processing?.Cancel();
        _recorder.Dispose();
        _muter.Restore();
    }

    /// <summary>只給自我檢查用：跳過錄音，直接用這段音訊跑轉文字、存紀錄、插入。</summary>
    internal async Task ProcessForTestingAsync(AudioPayload audio)
    {
        if (State != DictationState.Idle) return;
        SetState(DictationState.Processing);
        _overlay.ShowThinking();
        await ProcessAsync(new PendingDictation(audio, ForegroundApp.Capture()));
    }

    /// <summary>只給自我檢查用：按下「撤銷」。</summary>
    internal void UndoForTesting() => Undo();

    private void ShowCancelled(PendingDictation? pending)
    {
        _undoable = pending;
        if (pending is null)
        {
            _overlay.ShowToast(ToastKind.Info, "已取消口述。");
            return;
        }
        _overlay.ShowToast(ToastKind.Cancelled, "轉錄已取消", "撤銷", Undo);
    }

    private async void Undo()
    {
        var pending = _undoable;
        _undoable = null;
        if (pending is null || State != DictationState.Idle) return;
        SetState(DictationState.Processing);
        _overlay.ShowThinking();
        await ProcessAsync(pending);
    }

    private async Task ProcessAsync(PendingDictation pending)
    {
        var settings = _state.Settings;
        using var cts = new CancellationTokenSource();
        _processing = cts;
        string text;
        try
        {
            var provider = CreateProvider(settings);
            var request = new TranscriptionRequest(pending.Audio, settings.Language);
            text = (await provider.TranscribeAsync(request, cts.Token)).Trim();
        }
        catch (OperationCanceledException) when (cts.IsCancellationRequested)
        {
            SetState(DictationState.Idle);
            ShowCancelled(pending);
            return;
        }
        catch (SttException ex)
        {
            Log.Error("轉文字失敗", ex);
            EndWithError(ex.Message, pending);
            return;
        }
        catch (Exception ex)
        {
            Log.Error("轉文字失敗", ex);
            EndWithError("轉文字失敗：" + ex.Message, pending);
            return;
        }
        finally
        {
            _processing = null;
        }

        if (text.Length == 0)
        {
            SetState(DictationState.Idle);
            _overlay.ShowToast(ToastKind.Info, "沒有辨識到任何文字。");
            return;
        }

        string? conversionError = null;
        if (settings.ShouldConvertToTraditional)
        {
            var original = text;
            try
            {
                text = await Task.Run(() => ChineseConverter.SimplifiedToTaiwan.Convert(original));
            }
            catch (Exception ex)
            {
                // 轉換失敗時照樣使用原本的轉錄結果，不要讓使用者的內容消失。
                Log.Error("簡轉繁失敗，改用原本的文字", ex);
                text = original;
                conversionError = ex.Message;
            }
        }

        // 口述後潤飾：失敗、逾時或回傳空白時照樣插入原文，不要讓使用者的內容消失。
        bool polishFailed = false;
        if (settings.PolishEnabled)
        {
            using var polishCts = new CancellationTokenSource();
            _processing = polishCts;
            try
            {
                var polished = await PolishAsync(text, settings, polishCts.Token);
                if (polished is null) polishFailed = true;
                else text = polished;
            }
            catch (OperationCanceledException) when (polishCts.IsCancellationRequested)
            {
                SetState(DictationState.Idle);
                ShowCancelled(pending);
                return;
            }
            finally
            {
                _processing = null;
            }
        }

        _state.AddHistory(new HistoryEntry
        {
            Date = DateTimeOffset.Now,
            Text = text,
            Duration = pending.Audio.Duration,
            AppName = pending.Target.DisplayName,
            AppId = pending.Target.ProcessName,
        });

        await DeliverAsync(text, settings);
        if (conversionError is not null && !_overlay.IsShowingToast)
        {
            // 文字已經照原文送出，這裡只是讓使用者知道沒有轉成繁體。
            _overlay.ShowToast(ToastKind.Error, "沒有轉成繁體：" + conversionError);
        }
        else if (polishFailed && !_overlay.IsShowingToast)
        {
            _overlay.ShowToast(ToastKind.Info, "潤飾失敗，已插入原文");
        }
        SetState(DictationState.Idle);
    }

    /// <summary>
    /// 把轉寫文字交給文字模型整理。成功時回傳整理後（並依設定簡轉繁）的文字；
    /// 失敗、逾時或回傳空白時回傳 null。使用者取消時拋出 <see cref="OperationCanceledException"/>。
    /// </summary>
    private async Task<string?> PolishAsync(string text, AppSettings settings, CancellationToken cancellationToken)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(PolishTimeout);
        try
        {
            var request = new ChatRequest(
                PolishPrompt.System(settings.EffectivePolishSystemPrompt, settings.LlmSendDictionary ? _state.DictionaryHints() : []),
                PolishPrompt.UserMessage(text));
            var result = PolishPrompt.Clean(await CreateLlmProvider(settings).CompleteAsync(request, timeout.Token));
            if (result is null)
            {
                Log.Error("潤飾回傳空白，改用原文", null);
                return null;
            }
            if (settings.ShouldConvertToTraditional)
            {
                var polished = result;
                result = await Task.Run(() => ChineseConverter.SimplifiedToTaiwan.Convert(polished));
            }
            return result;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            Log.Error(timeout.IsCancellationRequested ? $"潤飾超過 {(int)PolishTimeout.TotalSeconds} 秒沒有回應，改用原文" : "潤飾失敗，改用原文", ex);
            return null;
        }
    }

    private async Task DeliverAsync(string text, AppSettings settings)
    {
        var current = ForegroundApp.Capture();
        if (ForegroundApp.InputBlockedByElevation(current))
        {
            await TextInserter.CopyAsync(text);
            _overlay.ShowToast(ToastKind.Copy, "目前的視窗以系統管理員身分執行，無法自動貼上。已複製到剪貼簿，請按 Ctrl+V。");
            return;
        }

        var focus = await FocusInspector.InspectAsync();
        if (focus == FocusKind.NotEditable)
        {
            _overlay.ShowToast(ToastKind.Copy, "沒有偵測到輸入欄位。", "複製最後的轉錄", () => CopyLastTranscript());
            return;
        }

        _overlay.HideOverlay();
        bool sent = await TextInserter.InsertAsync(text, settings.RestoreClipboard);
        if (!sent)
            _overlay.ShowToast(ToastKind.Copy, "無法自動貼上。", "複製最後的轉錄", () => CopyLastTranscript());
    }

    private void EndWithError(string message, PendingDictation? pending = null)
    {
        _muter.Restore();
        SetState(DictationState.Idle);
        _undoable = pending;
        if (pending is not null)
            _overlay.ShowToast(ToastKind.Error, message, "重試", Undo);
        else
            _overlay.ShowToast(ToastKind.Error, message);
    }

    private void OnRecorderFailed(Exception ex)
    {
        Log.Error("錄音中斷", ex);
        if (State != DictationState.Recording) return;
        _maxDurationTimer.Stop();
        _recorder.Abort();
        EndWithError("錄音中斷了（麥克風可能被拔除）。");
    }

    /// <summary>CI 的自我檢查連不到真的伺服器，用這兩個換成假的模型。App 裡不會設定。</summary>
    internal static Func<AppSettings, ISttProvider>? SttProviderOverride;
    internal static Func<AppSettings, ILlmProvider>? LlmProviderOverride;

    internal static ISttProvider CreateProvider(AppSettings settings) =>
        SttProviderOverride?.Invoke(settings)
            ?? new TranscribeHttpProvider(settings.SttEndpoint, settings.SttModel,
                string.IsNullOrWhiteSpace(settings.SttApiKey) ? null : settings.SttApiKey.Trim());

    internal static ILlmProvider CreateLlmProvider(AppSettings settings) =>
        LlmProviderOverride?.Invoke(settings)
            ?? new ChatCompletionsProvider(settings.LlmEndpoint, settings.LlmModel.Trim(),
                string.IsNullOrWhiteSpace(settings.LlmApiKey) ? null : settings.LlmApiKey.Trim());

    private void SetState(DictationState state)
    {
        if (State == state) return;
        State = state;
        StateChanged?.Invoke(state);
    }
}
