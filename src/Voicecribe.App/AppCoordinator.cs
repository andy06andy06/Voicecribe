using System.Text;
using System.Windows;
using System.Windows.Threading;
using Voicecribe.App.Audio;
using Voicecribe.App.Context;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Insert;
using Voicecribe.App.Overlay;
using Voicecribe.Core.Audio;
using Voicecribe.Core.Diagnostics;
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

/// <summary>這次錄音是口述（插入文字）還是直接問（回答顯示在卡片）。</summary>
public enum CaptureMode
{
    Dictation,
    Ask,
}

/// <summary>
/// 口述流程：快捷鍵 → 錄音 → 轉文字 → 插入或顯示複製卡片。
/// 直接問：快捷鍵 → 取得選取的文字 → 錄音 → 轉文字 → 問文字模型 → 回答逐字顯示在卡片。
/// 只在 UI 執行緒上使用。
/// </summary>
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
    private PendingCapture? _undoable;
    private int _session;

    // 直接問
    private CaptureMode _mode = CaptureMode.Dictation;
    private string? _askSelection;
    /// <summary>正在取得選取的文字（模擬 Ctrl+C 要等一下），這段時間忽略快捷鍵。</summary>
    private bool _grabbing;
    /// <summary>回答卡片開著。鍵盤 hook 執行緒也會讀取（判斷要不要攔 Esc）。</summary>
    private volatile bool _answerVisible;
    private bool _askStreaming;
    private bool _askFailed;
    private string _askQuestion = "";
    private string _askAnswer = "";
    private CancellationTokenSource? _askCts;

    /// <summary>一段錄好的音訊，失敗或取消後可以重新處理。Selection 只有直接問會用到。</summary>
    private sealed record PendingCapture(AudioPayload Audio, ForegroundAppInfo Target, CaptureMode Mode, string? Selection = null);

    public AppCoordinator(AppState state, KeyboardHook hook, OverlayWindow overlay)
    {
        _state = state;
        _hook = hook;
        _overlay = overlay;

        _hook.Triggered += Toggle;
        _hook.AskTriggered += ToggleAsk;
        _hook.EscapePressed += OnEscape;
        _hook.ShouldConsumeEscape = () => State != DictationState.Idle || _answerVisible;

        _overlay.DetachSelectionRequested += DetachSelection;
        _overlay.AnswerCopyRequested += CopyAnswer;
        _overlay.AnswerCloseRequested += CloseAnswer;
        // 卡片不在畫面上了，Esc 就要還給前景 App；回答照樣收完，存進歷史紀錄
        _overlay.AnswerReplaced += () => _answerVisible = false;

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

    /// <summary>正在口述、處理、抓選取內容，或顯示直接問的回答（自動更新會等到不忙時才安裝）。</summary>
    public bool IsBusy => State != DictationState.Idle || _answerVisible || _askStreaming || _grabbing;

    /// <summary>最後一筆紀錄要複製的文字（給「複製最後的轉錄」）：口述是轉錄，直接問是回答。</summary>
    public string? LastTranscript => _state.History.FirstOrDefault()?.CopyText;

    /// <summary>口述快捷鍵。</summary>
    public void Toggle()
    {
        if (_grabbing) return;
        if (AnswerShowing)
        {
            // 回答還在產生時不打斷；已經回答完就關掉卡片，直接開始口述
            if (_askStreaming) return;
            CloseAnswer();
        }
        switch (State)
        {
            case DictationState.Idle:
                Start();
                break;
            case DictationState.Recording:
                if (_mode == CaptureMode.Ask) return; // 直接問錄音中，要用直接問的快捷鍵結束
                _ = FinishAsync();
                break;
            case DictationState.Processing:
                break; // 處理中忽略
        }
    }

    /// <summary>直接問快捷鍵：開始（先取得選取的文字）或結束錄音；回答卡片開著時關掉卡片。</summary>
    public void ToggleAsk()
    {
        if (_grabbing) return;
        if (AnswerShowing)
        {
            CloseAnswer();
            return;
        }
        switch (State)
        {
            case DictationState.Idle:
                _ = StartAskAsync();
                break;
            case DictationState.Recording:
                if (_mode == CaptureMode.Ask) _ = FinishAsync();
                break;
            case DictationState.Processing:
                break;
        }
    }

    private async Task StartAskAsync()
    {
        _grabbing = true;
        string? selection = null;
        try
        {
            selection = await SelectionGrabber.GrabAsync();
        }
        catch (Exception ex)
        {
            Log.Error("取得選取的文字失敗", ex);
        }
        finally
        {
            _grabbing = false;
        }
        StartCapture(CaptureMode.Ask, string.IsNullOrWhiteSpace(selection) ? null : selection);
    }

    public void Start() => StartCapture(CaptureMode.Dictation, null);

    private void StartCapture(CaptureMode mode, string? selection)
    {
        if (State != DictationState.Idle) return;
        var settings = _state.Settings;
        _undoable = null;
        _mode = mode;
        _askSelection = selection;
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
        _overlay.ShowListening(asking: mode == CaptureMode.Ask, selection);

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
        await RunAsync(StopAndProcessAsync);
    }

    /// <summary>
    /// 執行錄音後的處理。途中發生沒預期到的錯誤時回到待命；
    /// 否則狀態會一直停在「處理中」，快捷鍵再也沒有反應。
    /// </summary>
    private async Task RunAsync(Func<Task> work)
    {
        int session = _session;
        try
        {
            await work();
        }
        catch (Exception ex)
        {
            Log.Error("處理錄音時發生錯誤", ex);
            if (session == _session && State == DictationState.Processing)
                EndWithError("發生錯誤：" + ex.Message);
        }
    }

    private async Task StopAndProcessAsync()
    {
        // 各階段花的時間，最後寫進紀錄檔
        var timer = new StageTimer();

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
        timer.Mark("停止錄音");

        if (DateTime.UtcNow - _recordingStarted < MinimumRecording || audio.Duration < MinimumRecording.TotalSeconds)
        {
            SetState(DictationState.Idle);
            _overlay.HideOverlay();
            return;
        }

        await ProcessAsync(CurrentCapture(audio), timer);
    }

    /// <summary>把剛錄好的音訊和這次的目標、模式、選取內容包在一起。</summary>
    private PendingCapture CurrentCapture(AudioPayload audio) =>
        new(audio, _target, _mode, _mode == CaptureMode.Ask ? _askSelection : null);

    private Task ProcessAsync(PendingCapture pending, StageTimer? timer = null) =>
        pending.Mode == CaptureMode.Ask ? ProcessAskAsync(pending, timer) : ProcessDictationAsync(pending, timer);

    /// <summary>把各階段花的時間寫進紀錄檔，例如「口述計時：錄音 3.2 秒、音訊 100 KB｜轉文字 820 ms｜…｜總共 2100 ms」。</summary>
    private static void LogTimings(StageTimer timer, string title, AudioPayload audio, string? note = null)
    {
        var line = timer.Summary(title, StageTimer.RecordingDetails(audio.Duration, audio.WavData.Length));
        Log.Info(note is null ? line : line + "｜" + note);
    }

    /// <summary>Esc：回答卡片開著時關掉卡片，否則取消錄音或轉錄。</summary>
    private void OnEscape()
    {
        if (State == DictationState.Idle && _answerVisible) CloseAnswer();
        else Cancel();
    }

    /// <summary>Esc 或 ✕：取消錄音或轉錄，可以在 4 秒內撤銷（直接問不能撤銷）。</summary>
    public async void Cancel()
    {
        switch (State)
        {
            case DictationState.Recording when _mode == CaptureMode.Ask:
            {
                _maxDurationTimer.Stop();
                SetState(DictationState.Processing);
                try
                {
                    await _recorder.StopAsync();
                }
                catch (Exception ex)
                {
                    Log.Error("取消時停止錄音失敗", ex);
                }
                _muter.Restore();
                SetState(DictationState.Idle);
                _overlay.ShowToast(ToastKind.Info, "已取消提問。");
                break;
            }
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
                ShowCancelled(audio is { Duration: > 0.3 } ? CurrentCapture(audio) : null);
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
        _askCts?.Cancel();
        _recorder.Dispose();
        _muter.Restore();
    }

    /// <summary>只給自我檢查用：跳過錄音，直接用這段音訊跑轉文字、存紀錄、插入。</summary>
    internal async Task ProcessForTestingAsync(AudioPayload audio)
    {
        if (State != DictationState.Idle) return;
        SetState(DictationState.Processing);
        _overlay.ShowThinking();
        await RunAsync(() => ProcessAsync(new PendingCapture(audio, ForegroundApp.Capture(), CaptureMode.Dictation)));
    }

    /// <summary>只給自我檢查用：按下「撤銷」或「重試」。</summary>
    internal void UndoForTesting() => Undo();

    /// <summary>只給自我檢查用：跳過取得選取文字與錄音，直接用這段音訊和選取內容跑直接問。</summary>
    internal async Task AskForTestingAsync(AudioPayload audio, string? selection)
    {
        if (State != DictationState.Idle) return;
        SetState(DictationState.Processing);
        _overlay.ShowThinking();
        await RunAsync(() => ProcessAsync(new PendingCapture(audio, ForegroundApp.Capture(), CaptureMode.Ask, selection)));
    }

    /// <summary>只給自我檢查用：回答卡片是否開著。</summary>
    internal bool IsAnswerVisibleForTesting => _answerVisible;

    // ---- 直接問 ----

    /// <summary>回答卡片真的還在畫面上（可能被其他提示卡片換掉了）。</summary>
    private bool AnswerShowing
    {
        get
        {
            if (_answerVisible && !_overlay.IsShowingAnswer)
            {
                _askCts?.Cancel();
                _answerVisible = false;
                _askStreaming = false;
            }
            return _answerVisible;
        }
    }

    private async Task ProcessAskAsync(PendingCapture pending, StageTimer? timer = null)
    {
        timer ??= new StageTimer();
        var settings = _state.Settings;
        var (audio, target, _, selection) = pending;
        string question;
        using (var cts = new CancellationTokenSource())
        {
            _processing = cts;
            try
            {
                var request = new TranscriptionRequest(audio, settings.Language);
                question = (await CreateProvider(settings).TranscribeAsync(request, cts.Token)).Trim();
            }
            catch (OperationCanceledException) when (cts.IsCancellationRequested)
            {
                SetState(DictationState.Idle);
                _overlay.ShowToast(ToastKind.Info, "已取消提問。");
                return;
            }
            catch (SttException ex)
            {
                Log.Error("直接問：轉文字失敗", ex);
                timer.Mark("轉文字（失敗）");
                LogTimings(timer, "直接問計時", audio, "轉文字失敗");
                EndWithError(ex.Message, pending);
                return;
            }
            catch (Exception ex)
            {
                Log.Error("直接問：轉文字失敗", ex);
                timer.Mark("轉文字（失敗）");
                LogTimings(timer, "直接問計時", audio, "轉文字失敗");
                EndWithError("轉文字失敗：" + ex.Message, pending);
                return;
            }
            finally
            {
                _processing = null;
            }
        }
        timer.Mark("轉文字");

        if (settings.ShouldConvertToTraditional)
        {
            question = ToTraditional(question);
            timer.Mark("簡轉繁");
        }
        if (question.Length == 0)
        {
            SetState(DictationState.Idle);
            _overlay.ShowToast(ToastKind.Info, "沒有偵測到語音。");
            return;
        }

        SetState(DictationState.Idle);
        _askQuestion = question;
        _askAnswer = "";
        _askFailed = false;
        _askStreaming = true;
        _answerVisible = true;
        _overlay.ShowAnswer(question);

        var askCts = new CancellationTokenSource();
        _askCts = askCts;
        // 卡片可能已經關掉、被換掉，或在顯示下一個問題；這時不能再動它
        bool IsCurrent() => _askCts == askCts;
        bool IsShowing() => IsCurrent() && _answerVisible;
        var raw = new StringBuilder();
        long lastUpdate = 0;
        try
        {
            var request = new ChatRequest(settings.EffectiveAskSystemPrompt, AskPrompt.UserMessage(question, selection));
            await foreach (var piece in CreateLlmProvider(settings).StreamAsync(request, askCts.Token))
            {
                if (raw.Length == 0) timer.Mark("等回答的第一個字");
                raw.Append(piece);
                long now = Environment.TickCount64;
                if (now - lastUpdate < 50) continue; // 太頻繁地重畫會卡
                lastUpdate = now;
                var partial = ReasoningText.Strip(raw.ToString());
                if (partial.Length == 0 || !IsShowing()) continue; // 模型還在思考，卡片維持「思考中…」
                _overlay.UpdateAnswer(settings.ShouldConvertToTraditional ? ToTraditional(partial) : partial, streaming: true);
            }

            var answer = ReasoningText.Strip(raw.ToString()).Trim();
            if (settings.ShouldConvertToTraditional) answer = ToTraditional(answer);
            timer.Mark(raw.Length == 0 ? "等回答" : "其餘的回答");
            LogTimings(timer, "直接問計時", audio);
            if (answer.Length == 0) throw LlmException.EmptyResponse();
            if (IsCurrent())
            {
                _askStreaming = false;
                _askAnswer = answer;
            }
            if (IsShowing()) _overlay.UpdateAnswer(answer, streaming: false);
            _state.AddHistory(new HistoryEntry
            {
                Date = DateTimeOffset.Now,
                Kind = HistoryKind.Ask,
                Text = question,
                Answer = answer,
                Duration = audio.Duration,
                AppName = target.DisplayName,
                AppId = target.ProcessName,
            });
        }
        catch (OperationCanceledException) when (askCts.IsCancellationRequested)
        {
            // 使用者關掉了卡片
        }
        catch (Exception ex)
        {
            Log.Error("直接問：文字模型回答失敗", ex);
            timer.Mark("回答（失敗）");
            LogTimings(timer, "直接問計時", audio, "回答失敗");
            if (IsCurrent()) _askFailed = true;
            if (IsShowing())
                _overlay.ShowAnswerError(ex is LlmException ? ex.Message : "文字模型回答失敗：" + ex.Message);
        }
        finally
        {
            if (IsCurrent())
            {
                _askStreaming = false;
                _askCts = null;
            }
            askCts.Dispose();
        }
    }

    /// <summary>簡轉繁時要照原樣保留的字典詞彙。</summary>
    private List<string> KeptTerms => _state.Dictionary.Select(t => t.Term).ToList();

    /// <summary>簡轉繁；失敗時用原文，不要讓內容消失。</summary>
    private string ToTraditional(string text)
    {
        try
        {
            return ChineseConverter.SimplifiedToTaiwan.Convert(text, KeptTerms);
        }
        catch (Exception ex)
        {
            Log.Error("簡轉繁失敗，改用原本的文字", ex);
            return text;
        }
    }

    /// <summary>關掉回答卡片；回答還在產生的話停止。</summary>
    public void CloseAnswer()
    {
        _askCts?.Cancel();
        _askStreaming = false;
        if (!_answerVisible) return;
        _answerVisible = false;
        if (_overlay.IsShowingAnswer) _overlay.HideOverlay();
    }

    /// <summary>直接問錄音中：不附上選取的文字。</summary>
    public void DetachSelection()
    {
        if (State != DictationState.Recording || _mode != CaptureMode.Ask) return;
        _askSelection = null;
        _overlay.HideSelectionChip();
    }

    /// <summary>複製回答；回答失敗時複製問題（可以貼到別的地方再問）。</summary>
    public async void CopyAnswer()
    {
        var text = _askFailed || _askAnswer.Length == 0 ? _askQuestion : _askAnswer;
        if (text.Length == 0) return;
        if (await TextInserter.CopyAsync(text)) _overlay.ShowAnswerCopied();
    }

    private void ShowCancelled(PendingCapture? pending)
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
        await RunAsync(() => ProcessAsync(pending));
    }

    private async Task ProcessDictationAsync(PendingCapture pending, StageTimer? timer = null)
    {
        // 撤銷後重新處理時從這裡開始計時
        timer ??= new StageTimer();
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
            timer.Mark("轉文字（失敗）");
            LogTimings(timer, "口述計時", pending.Audio, "轉文字失敗");
            EndWithError(ex.Message, pending);
            return;
        }
        catch (Exception ex)
        {
            Log.Error("轉文字失敗", ex);
            timer.Mark("轉文字（失敗）");
            LogTimings(timer, "口述計時", pending.Audio, "轉文字失敗");
            EndWithError("轉文字失敗：" + ex.Message, pending);
            return;
        }
        finally
        {
            _processing = null;
        }
        timer.Mark("轉文字");

        if (text.Length == 0)
        {
            LogTimings(timer, "口述計時", pending.Audio, "沒有辨識到任何文字");
            SetState(DictationState.Idle);
            _overlay.ShowToast(ToastKind.Info, "沒有辨識到任何文字。");
            return;
        }

        string? conversionError = null;
        if (settings.ShouldConvertToTraditional)
        {
            var original = text;
            var keep = KeptTerms;
            try
            {
                text = await Task.Run(() => ChineseConverter.SimplifiedToTaiwan.Convert(original, keep));
            }
            catch (Exception ex)
            {
                // 轉換失敗時照樣使用原本的轉錄結果，不要讓使用者的內容消失。
                Log.Error("簡轉繁失敗，改用原本的文字", ex);
                text = original;
                conversionError = ex.Message;
            }
            timer.Mark("簡轉繁");
        }

        // 口述後潤飾（一律開啟）：失敗、逾時或回傳空白時照樣插入原文，不要讓使用者的內容消失。
        bool polishFailed = false;
        {
            using var polishCts = new CancellationTokenSource();
            _processing = polishCts;
            _overlay.SetThinkingStage(ThinkingStage.Polishing);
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
            timer.Mark(polishFailed ? "潤飾（失敗，改用原文）" : "潤飾");
        }

        _state.AddHistory(new HistoryEntry
        {
            Date = DateTimeOffset.Now,
            Text = text,
            Duration = pending.Audio.Duration,
            AppName = pending.Target.DisplayName,
            AppId = pending.Target.ProcessName,
        });

        await DeliverAsync(text, settings, timer, pending.Audio);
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
                PolishPrompt.System(settings.EffectivePolishSystemPrompt, settings.LlmSendDictionary ? _state.Dictionary : Array.Empty<DictionaryTerm>()),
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
                var keep = KeptTerms;
                result = await Task.Run(() => ChineseConverter.SimplifiedToTaiwan.Convert(polished, keep));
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

    private async Task DeliverAsync(string text, AppSettings settings, StageTimer timer, AudioPayload audio)
    {
        var current = ForegroundApp.Capture();
        if (ForegroundApp.InputBlockedByElevation(current))
        {
            await TextInserter.CopyAsync(text);
            timer.Mark("複製");
            LogTimings(timer, "口述計時", audio, "視窗以系統管理員身分執行，改成複製");
            _overlay.ShowToast(ToastKind.Copy, "目前的視窗以系統管理員身分執行，無法自動貼上。已複製到剪貼簿，請按 Ctrl+V。");
            return;
        }

        var focus = await FocusInspector.InspectAsync();
        timer.Mark("檢查輸入框");
        if (focus == FocusKind.NotEditable)
        {
            LogTimings(timer, "口述計時", audio, "沒有輸入框，改成複製");
            _overlay.ShowToast(ToastKind.Copy, "沒有偵測到輸入欄位。", "複製最後的轉錄", () => CopyLastTranscript());
            return;
        }

        _overlay.HideOverlay();
        // 送出 Ctrl+V 時記下時間；InsertAsync 之後還會等一下再還原剪貼簿，那段不算
        bool sent = await TextInserter.InsertAsync(text, settings.RestoreClipboard, onPaste: () => timer.Mark("貼上"));
        LogTimings(timer, "口述計時", audio, sent ? null : "無法自動貼上");
        if (!sent)
            _overlay.ShowToast(ToastKind.Copy, "無法自動貼上。", "複製最後的轉錄", () => CopyLastTranscript());
    }

    private void EndWithError(string message, PendingCapture? pending = null, string retryText = "重試")
    {
        _muter.Restore();
        SetState(DictationState.Idle);
        _undoable = pending;
        if (pending is not null)
            _overlay.ShowToast(ToastKind.Error, message, retryText, Undo);
        else
            _overlay.ShowToast(ToastKind.Error, message);
    }

    /// <summary>錄音途中麥克風斷線：已經錄到的部分留著，讓使用者決定要不要轉錄。</summary>
    private async void OnRecorderFailed(Exception ex)
    {
        Log.Error("錄音中斷", ex);
        if (State != DictationState.Recording) return;
        _maxDurationTimer.Stop();
        SetState(DictationState.Processing);
        AudioPayload? audio = null;
        try
        {
            audio = await _recorder.StopAsync();
        }
        catch (Exception stopError)
        {
            Log.Error("錄音中斷後取出音訊失敗", stopError);
        }
        EndWithError("錄音中斷了（麥克風可能被拔除）。",
            audio is { Duration: > 0.3 } ? CurrentCapture(audio) : null, "轉錄已錄到的部分");
    }

    /// <summary>CI 的自我檢查連不到真的伺服器，用這兩個換成假的模型。App 裡不會設定。</summary>
    internal static Func<AppSettings, ISttProvider>? SttProviderOverride;
    internal static Func<AppSettings, ILlmProvider>? LlmProviderOverride;

    internal static ISttProvider CreateProvider(AppSettings settings) =>
        SttProviderOverride?.Invoke(settings)
            ?? new TranscribeHttpProvider(settings.SttEndpoint, settings.SttModel.Trim(),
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
