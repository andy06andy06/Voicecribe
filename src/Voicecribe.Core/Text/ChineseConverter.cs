using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;

namespace Voicecribe.Core.Text;

/// <summary>
/// 簡體中文轉繁體中文（台灣字形），結果與 OpenCC 的 s2tw 設定相同。
/// 資料檔 s2tw.txt 由 scripts/opencc/build_s2tw.py 從 OpenCC 的詞典產生。
///
/// 轉換規則（和 OpenCC 一致）：
/// 1. 先把 CJK 相容表意文字換成一般字（normalize）。
/// 2. 由左到右找最長的詞組（phrases）。匹配到的詞組自成一段；
///    沒匹配到的字逐字查單字表（characters），連續的這種字合成一段。
/// 3. 每一段的結果再用台灣字形表（variants）做最長優先的替換。
/// </summary>
public sealed class ChineseConverter
{
    private static readonly Lazy<ChineseConverter> s_simplifiedToTaiwan = new(LoadEmbedded);

    /// <summary>內建的簡體 → 繁體（台灣字形）轉換器。第一次使用時載入，可以在背景先呼叫 <see cref="Preload"/>。</summary>
    public static ChineseConverter SimplifiedToTaiwan => s_simplifiedToTaiwan.Value;

    /// <summary>在背景先載入資料，避免第一次轉換時延遲。</summary>
    public static void Preload() => _ = Task.Run(() => s_simplifiedToTaiwan.Value);

    private readonly Dictionary<string, string> _normalize;
    private readonly Dictionary<string, string> _phrases;
    private readonly Dictionary<string, string> _characters;
    private readonly Dictionary<string, string> _variants;
    private readonly HashSet<int> _phraseStarts;
    private readonly HashSet<int> _variantStarts;
    private readonly int _maxPhraseLength;
    private readonly int _maxVariantLength;

    private ChineseConverter(
        Dictionary<string, string> normalize,
        Dictionary<string, string> phrases,
        Dictionary<string, string> characters,
        Dictionary<string, string> variants)
    {
        _normalize = normalize;
        _phrases = phrases;
        _characters = characters;
        _variants = variants;
        (_phraseStarts, _maxPhraseLength) = Index(phrases);
        (_variantStarts, _maxVariantLength) = Index(variants);
    }

    /// <summary>讀取 s2tw.txt 格式的資料。</summary>
    public static ChineseConverter Parse(TextReader reader)
    {
        var sections = new Dictionary<string, Dictionary<string, string>>(StringComparer.Ordinal);
        Dictionary<string, string>? current = null;
        string? line;
        while ((line = reader.ReadLine()) is not null)
        {
            if (line.Length == 0 || line[0] == '#') continue;
            if (line[0] == '[' && line[^1] == ']')
            {
                var name = line[1..^1];
                if (!sections.TryGetValue(name, out current))
                {
                    current = new Dictionary<string, string>(StringComparer.Ordinal);
                    sections[name] = current;
                }
                continue;
            }
            if (current is null) throw new FormatException("簡轉繁資料格式錯誤：資料出現在區段標題之前。");

            var tab = line.IndexOf('\t');
            var key = tab < 0 ? line : line[..tab];
            var value = tab < 0 ? key : line[(tab + 1)..];
            current.TryAdd(key, value);
        }

        Dictionary<string, string> Section(string name) =>
            sections.TryGetValue(name, out var table)
                ? table
                : throw new FormatException($"簡轉繁資料缺少 [{name}] 區段。");

        return new ChineseConverter(Section("normalize"), Section("phrases"), Section("characters"), Section("variants"));
    }

    private static ChineseConverter LoadEmbedded()
    {
        var assembly = typeof(ChineseConverter).Assembly;
        using var stream = assembly.GetManifestResourceStream("Voicecribe.Core.Text.s2tw.txt")
            ?? throw new InvalidOperationException("找不到內建的簡轉繁資料（s2tw.txt）。");
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return Parse(reader);
    }

    /// <summary>把簡體中文轉成繁體中文（台灣字形）。非中文的部分保持不變。</summary>
    public string Convert(string? text)
    {
        if (string.IsNullOrEmpty(text)) return text ?? "";

        var source = Normalize(text);
        var starts = CodePointStarts(source);
        var count = starts.Length - 1;
        var output = new StringBuilder(source.Length);
        var run = new StringBuilder();

        var i = 0;
        while (i < count)
        {
            if (TryMatchLongest(_phrases, _phraseStarts, _maxPhraseLength, source, starts, i, out var length, out var phrase))
            {
                if (run.Length > 0)
                {
                    AppendVariants(run.ToString(), output);
                    run.Clear();
                }
                AppendVariants(phrase, output);
                i += length;
            }
            else
            {
                var ch = source.Substring(starts[i], starts[i + 1] - starts[i]);
                run.Append(_characters.TryGetValue(ch, out var converted) ? converted : ch);
                i++;
            }
        }
        if (run.Length > 0) AppendVariants(run.ToString(), output);
        return output.ToString();
    }

    /// <summary>
    /// 同上，但 <paramref name="keep"/> 裡的詞（字典詞彙）照原樣保留。
    /// 例如字典有「范語彤」時，不會再把姓氏「范」轉成「範」。
    /// </summary>
    public string Convert(string? text, IEnumerable<string> keep)
    {
        if (string.IsNullOrEmpty(text)) return text ?? "";
        // 長的詞先比對，「台積電子」才不會只保留「台積」
        var terms = keep.Select(t => t.Trim()).Where(t => t.Length > 0)
            .OrderByDescending(t => t.Length).Select(Regex.Escape).ToList();
        if (terms.Count == 0) return Convert(text);

        var output = new StringBuilder(text.Length);
        var end = 0;
        foreach (Match match in Regex.Matches(text, string.Join('|', terms)))
        {
            output.Append(Convert(text[end..match.Index])).Append(match.Value);
            end = match.Index + match.Length;
        }
        return output.Append(Convert(text[end..])).ToString();
    }

    private string Normalize(string text)
    {
        StringBuilder? builder = null;
        var starts = CodePointStarts(text);
        for (var i = 0; i < starts.Length - 1; i++)
        {
            var ch = text.Substring(starts[i], starts[i + 1] - starts[i]);
            if (_normalize.TryGetValue(ch, out var replaced))
            {
                builder ??= new StringBuilder(text, 0, starts[i], text.Length);
                builder.Append(replaced);
            }
            else
            {
                builder?.Append(ch);
            }
        }
        return builder?.ToString() ?? text;
    }

    /// <summary>對一段文字套用台灣字形（最長優先）。</summary>
    private void AppendVariants(string segment, StringBuilder output)
    {
        var starts = CodePointStarts(segment);
        var count = starts.Length - 1;
        var i = 0;
        while (i < count)
        {
            if (TryMatchLongest(_variants, _variantStarts, _maxVariantLength, segment, starts, i, out var length, out var value))
            {
                output.Append(value);
                i += length;
            }
            else
            {
                output.Append(segment, starts[i], starts[i + 1] - starts[i]);
                i++;
            }
        }
    }

    private static bool TryMatchLongest(
        Dictionary<string, string> table,
        HashSet<int> firstCodePoints,
        int maxLength,
        string text,
        int[] starts,
        int index,
        out int length,
        out string value)
    {
        length = 0;
        value = "";
        if (!firstCodePoints.Contains(CodePointAt(text, starts[index]))) return false;

        var count = starts.Length - 1;
        for (var n = Math.Min(maxLength, count - index); n >= 1; n--)
        {
            var key = text.Substring(starts[index], starts[index + n] - starts[index]);
            if (table.TryGetValue(key, out var found))
            {
                length = n;
                value = found;
                return true;
            }
        }
        return false;
    }

    /// <summary>每個 Unicode 字元（code point）在字串裡的起點，最後一個元素是字串長度。</summary>
    private static int[] CodePointStarts(string text)
    {
        var starts = new List<int>(text.Length + 1);
        for (var i = 0; i < text.Length; i++)
        {
            starts.Add(i);
            if (char.IsHighSurrogate(text[i]) && i + 1 < text.Length && char.IsLowSurrogate(text[i + 1])) i++;
        }
        starts.Add(text.Length);
        return starts.ToArray();
    }

    /// <summary>取得 index 位置的 code point；落單的 surrogate 直接回傳它本身的值，不丟例外。</summary>
    private static int CodePointAt(string text, int index) =>
        char.IsHighSurrogate(text[index]) && index + 1 < text.Length && char.IsLowSurrogate(text[index + 1])
            ? char.ConvertToUtf32(text[index], text[index + 1])
            : text[index];

    private static (HashSet<int> FirstCodePoints, int MaxLength) Index(Dictionary<string, string> table)
    {
        var first = new HashSet<int>();
        var max = 0;
        foreach (var key in table.Keys)
        {
            if (key.Length == 0) continue;
            first.Add(CodePointAt(key, 0));
            max = Math.Max(max, CodePointStarts(key).Length - 1);
        }
        return (first, max);
    }
}
