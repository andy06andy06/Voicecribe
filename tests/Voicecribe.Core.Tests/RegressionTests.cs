using System.Net;
using System.Text;
using Voicecribe.Core.Hotkeys;
using Voicecribe.Core.Llm;
using Voicecribe.Core.Models;
using Voicecribe.Core.Stats;
using Voicecribe.Core.Store;
using Voicecribe.Core.Stt;
using Xunit;

namespace Voicecribe.Core.Tests;

/// <summary>全面審查時找到的 bug：每一個都先用測試重現，再修正。</summary>
public class HeatmapPagingTests
{
    // 2026-12-23 是週三
    private static readonly DateTimeOffset Now = new(2026, 12, 23, 10, 0, 0, TimeSpan.Zero);

    private static HistoryEntry Entry(int year, int month, int day, string text = "你好") =>
        new() { Date = new DateTimeOffset(year, month, day, 12, 0, 0, TimeSpan.Zero), Text = text, Duration = 1 };

    [Fact]
    public void OlderPageShowsWholeLastWeek()
    {
        // 往前翻一頁（8 週）時，最後一週是 10/25（日）到 10/31（六），週四之後也是過去的日子
        var weeks = StatsCalculator.Heatmap([Entry(2026, 10, 30)], 8, Now, TimeZoneInfo.Utc, weeksBack: 8);
        var last = weeks[^1];
        Assert.Equal(new DateOnly(2026, 10, 25), last.StartDate);
        Assert.All(last.Days, day => Assert.False(day.IsFuture, $"{day.Date} 不是未來"));
        Assert.Equal(2, last.Days[5].Words);
        Assert.True(last.Days[5].Level > 0);
    }

    [Fact]
    public void LatestPageStillHidesDaysAfterToday()
    {
        var last = StatsCalculator.Heatmap([], 8, Now, TimeZoneInfo.Utc)[^1];
        Assert.Equal([false, false, false, false, true, true, true], last.Days.Select(d => d.IsFuture));
    }

    [Fact]
    public void PagesDoNotOverlapOrSkipWeeks()
    {
        var latest = StatsCalculator.Heatmap([], 8, Now, TimeZoneInfo.Utc);
        var older = StatsCalculator.Heatmap([], 8, Now, TimeZoneInfo.Utc, weeksBack: 8);
        Assert.Equal(latest[0].StartDate, older[^1].StartDate.AddDays(7));
    }
}

public class HotkeyStuckModifierTests
{
    private const int LeftWin = 0x5B;
    private const int RightAlt = 0xA5;
    private const int L = 0x4C;

    /// <summary>
    /// Win + L 鎖定電腦：放開按鍵的事件送到登入畫面，我們收不到，matcher 以為 Win 還按著。
    /// 解鎖後單按 Right Alt 要照樣觸發。
    /// </summary>
    [Fact]
    public void HotkeyWorksAfterKeyUpWasMissed()
    {
        var matcher = new HotkeyMatcher([HotkeyCombo.RightAlt]);
        matcher.KeyDown(LeftWin, false, 0);
        matcher.KeyDown(L, false, 0.1);

        matcher.SyncHeld(_ => false); // 解鎖後，系統回報沒有按著任何修飾鍵
        matcher.KeyDown(RightAlt, false, 60);
        Assert.True(matcher.KeyUp(RightAlt, 60.1).Trigger);
    }

    [Fact]
    public void SyncKeepsModifiersThatAreReallyDown()
    {
        var combo = new HotkeyCombo([ModifierKey.LeftCtrl, ModifierKey.LeftAlt], 0x44, "D");
        var matcher = new HotkeyMatcher([combo]);
        matcher.KeyDown(ModifierKey.LeftCtrl.VirtualKey(), false, 0);
        matcher.KeyDown(ModifierKey.LeftAlt.VirtualKey(), false, 0.1);
        matcher.SyncHeld(_ => true);
        Assert.True(matcher.KeyDown(0x44, false, 0.2).Trigger);
    }

    [Fact]
    public void StaleModifierDoesNotJoinTheNextCombo()
    {
        // Left Win 其實早就放開了；接著真的按 Right Ctrl + Right Alt
        var matcher = new HotkeyMatcher([HotkeyCombo.DefaultAsk]);
        matcher.KeyDown(LeftWin, false, 0);
        matcher.SyncHeld(_ => false);
        matcher.KeyDown(ModifierKey.RightCtrl.VirtualKey(), false, 10);
        matcher.SyncHeld(m => m == ModifierKey.RightCtrl);
        matcher.KeyDown(RightAlt, false, 10.1);
        matcher.KeyUp(RightAlt, 10.2);
        Assert.True(matcher.KeyUp(ModifierKey.RightCtrl.VirtualKey(), 10.3).Trigger);
    }

    /// <summary>按住修飾鍵點滑鼠（例如 Ctrl + 點連結）不是「單按一下」。</summary>
    [Fact]
    public void ModifierWithMouseClickDoesNotTrigger()
    {
        int rightCtrl = ModifierKey.RightCtrl.VirtualKey();
        var matcher = new HotkeyMatcher([new HotkeyCombo([ModifierKey.RightCtrl])]);
        matcher.KeyDown(rightCtrl, false, 0);
        matcher.NoteOtherInput();
        Assert.False(matcher.KeyUp(rightCtrl, 0.3).Trigger);

        // 下一次單按不受影響
        matcher.KeyDown(rightCtrl, false, 1);
        Assert.True(matcher.KeyUp(rightCtrl, 1.1).Trigger);
    }

    [Fact]
    public void MouseClickWithoutModifierIsIgnored()
    {
        var matcher = new HotkeyMatcher([HotkeyCombo.RightAlt]);
        matcher.NoteOtherInput();
        matcher.KeyDown(RightAlt, false, 1);
        Assert.True(matcher.KeyUp(RightAlt, 1.1).Trigger);
    }
}

public class StreamErrorTests
{
    private static ChatCompletionsProvider Provider(string body) =>
        new("http://h:8001", "m", client: new HttpClient(new Handler(body)));

    private static async Task<(string Text, LlmException? Error)> Read(string body)
    {
        var text = new StringBuilder();
        try
        {
            await foreach (var piece in Provider(body).StreamAsync(new ChatRequest("S", "Q"))) text.Append(piece);
            return (text.ToString(), null);
        }
        catch (LlmException ex)
        {
            return (text.ToString(), ex);
        }
    }

    /// <summary>伺服器回答到一半出錯（HTTP 已經是 200）：不能把半截的回答當成完整的回答。</summary>
    [Fact]
    public async Task ErrorInTheMiddleOfStreamThrows()
    {
        var (text, error) = await Read(
            "data: {\"choices\":[{\"delta\":{\"content\":\"前半段\"}}]}\n\n" +
            "data: {\"error\":{\"message\":\"CUDA out of memory\",\"type\":\"InternalServerError\",\"code\":500}}\n\n" +
            "data: [DONE]\n\n");
        Assert.Equal("前半段", text);
        Assert.NotNull(error);
        Assert.Contains("CUDA out of memory", error.Message);
    }

    [Theory]
    [InlineData("data: {\"error\":\"model overloaded\"}")]
    [InlineData("data: {\"object\":\"error\",\"message\":\"model overloaded\",\"code\":400}")]
    public async Task ErrorAsFirstEventKeepsServerMessage(string line)
    {
        var (_, error) = await Read(line + "\n\ndata: [DONE]\n\n");
        Assert.NotNull(error);
        Assert.Contains("model overloaded", error.Message);
    }

    [Fact]
    public async Task NullErrorFieldIsNotAnError()
    {
        var (text, error) = await Read("data: {\"error\":null,\"choices\":[{\"delta\":{\"content\":\"好\"}}]}\n\ndata: [DONE]\n\n");
        Assert.Null(error);
        Assert.Equal("好", text);
    }

    private sealed class Handler(string body) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body, Encoding.UTF8, "text/event-stream") });
    }
}

public class ReasoningTextTests
{
    [Theory]
    [InlineData("<think>\n使用者想整理文字。\n</think>\n\n明天下午四點開會。", "明天下午四點開會。")]
    [InlineData("\n<think></think>\n明天開會。", "明天開會。")]
    // 有些模型的 chat template 已經先放了 <think>，回應裡只看得到結尾
    [InlineData("先看看逐字稿。\n</think>\n\n明天開會。", "明天開會。")]
    // 還在思考就被截斷：沒有可用的內容
    [InlineData("<think>\n使用者想", "")]
    // 一般文字和內文提到標籤時都不動
    [InlineData("明天開會。", "明天開會。")]
    [InlineData("Qwen 會輸出 <think>…</think> 標籤。", "Qwen 會輸出 <think>…</think> 標籤。")]
    [InlineData("結尾的 </think> 標籤不見了。", "結尾的 </think> 標籤不見了。")]
    public void RemovesReasoning(string input, string expected) => Assert.Equal(expected, ReasoningText.Strip(input));

    [Fact]
    public void PolishNeverInsertsReasoning()
    {
        Assert.Equal("你好。", PolishPrompt.Clean("<think>\n整理一下\n</think>\n\n<transcript>\n你好。\n</transcript>"));
        Assert.Null(PolishPrompt.Clean("<think>\n想到一半"));
    }
}

public class SalvageStoreTests : IDisposable
{
    private readonly string _dir = Directory.CreateTempSubdirectory("voicecribe-salvage").FullName;

    public void Dispose() => Directory.Delete(_dir, recursive: true);

    private string Write(string name, string json)
    {
        var path = Path.Combine(_dir, name);
        File.WriteAllText(path, json);
        return path;
    }

    /// <summary>一筆讀不懂（例如新版才有的種類）時，其他筆不能跟著消失。</summary>
    [Fact]
    public void OneBadHistoryEntryDoesNotDropTheRest()
    {
        var path = Write("history.json", """
            [
              { "id": "6b1f3c52-0000-4000-8000-000000000001", "date": "2026-12-23T10:00:00+08:00", "text": "第一筆", "duration": 1, "kind": "dictation" },
              { "id": "6b1f3c52-0000-4000-8000-000000000002", "date": "2026-12-22T10:00:00+08:00", "text": "第二筆", "duration": 1, "kind": "fromTheFuture" },
              { "id": "6b1f3c52-0000-4000-8000-000000000003", "date": "2026-12-21T10:00:00+08:00", "text": "第三筆", "duration": 1 }
            ]
            """);
        var store = new JsonFileStore<List<HistoryEntry>>(path);
        Assert.Equal(["第一筆", "第三筆"], store.Load(() => []).Select(e => e.Text));
        // 原檔留一份備份，之後讀到的是救回來的內容
        Assert.Contains("第二筆", File.ReadAllText(path + ".corrupt"));
        Assert.Equal(2, store.Load(() => []).Count);
    }

    /// <summary>設定裡一個欄位讀不懂時，只有那個欄位回到預設，伺服器位址和 API Key 要留著。</summary>
    [Fact]
    public void OneBadSettingDoesNotResetTheRest()
    {
        var path = Write("settings.json", """
            { "sttEndpoint": "http://stt.example:8000", "sttApiKey": "k", "language": "klingon", "typingWpm": 60 }
            """);
        var settings = new JsonFileStore<AppSettings>(path).Load(() => new AppSettings());
        Assert.Equal("http://stt.example:8000", settings.SttEndpoint);
        Assert.Equal("k", settings.SttApiKey);
        Assert.Equal(60, settings.TypingWpm);
        Assert.Equal(TranscriptionLanguage.Auto, settings.Language);
    }

    [Fact]
    public void TruncatedFileFallsBackToDefaultAndKeepsBackup()
    {
        var path = Write("history.json", "[ { \"text\": \"寫到一半");
        Assert.Empty(new JsonFileStore<List<HistoryEntry>>(path).Load(() => []));
        Assert.Contains("寫到一半", File.ReadAllText(path + ".corrupt"));
    }

    /// <summary>檔案第二次壞掉時，第一次的備份（可能是唯一完整的一份）不能被蓋掉。</summary>
    [Fact]
    public void SecondCorruptionKeepsTheFirstBackup()
    {
        var path = Write("history.json", "第一次壞掉");
        var store = new JsonFileStore<List<HistoryEntry>>(path);
        store.Load(() => []);
        Write("history.json", "第二次壞掉");
        store.Load(() => []);
        var backups = Directory.GetFiles(_dir, "history.json.corrupt*").Select(File.ReadAllText).ToList();
        Assert.Contains("第一次壞掉", backups);
        Assert.Contains("第二次壞掉", backups);
    }

    [Fact]
    public void BadWindowBoundsAreNotGuessed()
    {
        var path = Write("window.json", """{ "left": "x", "top": 1, "width": 800, "height": 600, "maximized": false }""");
        Assert.Null(new JsonFileStore<WindowBounds>(path).Load(() => null!));
    }
}

public class LocalServerSettingsTests
{
    private const string LocalModel = "CohereLabs/cohere-transcribe-03-2026";

    private static AppSettings Read(string json) =>
        System.Text.Json.JsonSerializer.Deserialize<AppSettings>(json, JsonDefaults.Options)!.Normalized();

    /// <summary>
    /// 伺服器跑在同一台電腦時，位址就是 localhost、模型名稱就是 vLLM 的完整名稱。
    /// 這些剛好是 0.1.0 的預設值，但使用者自己填的不能被清掉。
    /// </summary>
    [Fact]
    public void LocalServerTypedByUserIsKept()
    {
        var typed = (new AppSettings() with
        {
            SttEndpoint = "http://localhost:8000", SttModel = LocalModel, LlmEndpoint = "http://localhost:8001",
        }).Normalized();
        Assert.Equal("http://localhost:8000", typed.SttEndpoint);
        Assert.Equal(LocalModel, typed.SttModel);
        Assert.Equal("http://localhost:8001", typed.LlmEndpoint);

        // 存檔後再打開也一樣
        var reopened = Read(System.Text.Json.JsonSerializer.Serialize(typed, JsonDefaults.Options));
        Assert.Equal(typed, reopened);
        Assert.Equal("http://localhost:8000", reopened.SttEndpoint);
    }

    /// <summary>從 0.1.0 的設定檔（有 sttUseMock 欄位）升級後，再填 localhost 也要留得住。</summary>
    [Fact]
    public void LocalServerTypedAfterUpgradeIsKept()
    {
        var upgraded = Read($$"""{"sttUseMock":true,"sttEndpoint":"http://localhost:8000","sttModel":"{{LocalModel}}","llmEndpoint":"http://localhost:8001"}""");
        Assert.Equal("", upgraded.SttEndpoint);
        Assert.Equal("cohere", upgraded.SttModel);
        Assert.Equal("", upgraded.LlmEndpoint);

        var typed = (upgraded with { SttEndpoint = "http://localhost:8000" }).Normalized();
        Assert.Equal("http://localhost:8000", typed.SttEndpoint);
        var json = System.Text.Json.JsonSerializer.Serialize(typed, JsonDefaults.Options);
        Assert.DoesNotContain("UseMock", json);
        Assert.Equal("http://localhost:8000", Read(json).SttEndpoint);
    }
}

public class AskSelectionTests
{
    /// <summary>選取的內容本身有 ``` 時（例如 README），外層要用更長的圍欄，模型才分得清哪裡結束。</summary>
    [Fact]
    public void SelectionWithCodeFenceUsesLongerFence() =>
        Assert.Equal("以下是我選取的內容：\n````\n```js\nlet x\n```\n````\n\n解釋", AskPrompt.UserMessage("解釋", "```js\nlet x\n```"));

    /// <summary>截斷的位置剛好在 emoji 中間時，不能留下半個字。</summary>
    [Fact]
    public void TruncationDoesNotSplitEmoji()
    {
        var message = AskPrompt.UserMessage("Q", new string('a', AskPrompt.MaxSelectionLength - 1) + "😀" + new string('b', 10));
        Assert.Contains("a（已截斷）", message);
        Assert.DoesNotContain(message, c => char.IsSurrogate(c));
    }
}

public class MalformedCompletionTests
{
    [Theory]
    [InlineData("""{"choices":[null]}""")]
    [InlineData("""{"choices":[{"message":null}]}""")]
    [InlineData("""{"choices":["text"]}""")]
    public void UnexpectedShapeIsAnLlmError(string body) =>
        Assert.Throws<LlmException>(() => ChatCompletionsProvider.ParseCompletion(body));

    [Fact]
    public void UnexpectedStreamShapeIsIgnored() => Assert.Null(SseParser.ParseLine("data: {\"choices\":[null]}"));
}

public class HtmlTranscriptTests
{
    /// <summary>伺服器前面的登入頁或錯誤頁（HTTP 200）不能被當成轉錄結果貼出去。</summary>
    [Theory]
    [InlineData("<!DOCTYPE html>\n<html><body>Sign in</body></html>")]
    [InlineData("  <html lang=\"zh\"><head></head></html>")]
    public void HtmlPageIsNotATranscript(string body) =>
        Assert.Throws<SttException>(() => TranscribeHttpProvider.ParseResponse(body));

    [Fact]
    public void PlainTextStillWorks() => Assert.Equal("明天開會。", TranscribeHttpProvider.ParseResponse("明天開會。\n"));
}
