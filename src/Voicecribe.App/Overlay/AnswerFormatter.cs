using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace Voicecribe.App.Overlay;

/// <summary>
/// 把文字模型的回答（簡單的 Markdown）畫進 TextBlock：
/// 標題（#）變粗體、條列（- * 1.）加上項目符號、**粗體**、`程式碼`。其他照原樣顯示。
/// </summary>
public static partial class AnswerFormatter
{
    private static readonly FontFamily CodeFont = new("Cascadia Mono, Consolas, Microsoft JhengHei UI");

    [GeneratedRegex(@"^(\s*)([-*+]|\d+[.)])\s+(.*)$")]
    private static partial Regex ListItem();

    [GeneratedRegex(@"^#{1,6}\s+(.*)$")]
    private static partial Regex Heading();

    [GeneratedRegex(@"(\*\*[^*]+\*\*|`[^`]+`)")]
    private static partial Regex InlineMarks();

    public static void Render(TextBlock target, string text, bool streaming)
    {
        target.Inlines.Clear();
        var lines = (text ?? "").Replace("\r\n", "\n").Split('\n');
        bool inCode = false;
        for (int i = 0; i < lines.Length; i++)
        {
            var line = lines[i];
            if (i > 0) target.Inlines.Add(new LineBreak());

            if (line.TrimStart().StartsWith("```", StringComparison.Ordinal))
            {
                inCode = !inCode;
                continue;
            }
            if (inCode)
            {
                target.Inlines.Add(new Run(line) { FontFamily = CodeFont, FontSize = 13 });
                continue;
            }

            if (Heading().Match(line) is { Success: true } heading)
            {
                AddInline(target.Inlines, heading.Groups[1].Value, bold: true);
                continue;
            }
            if (ListItem().Match(line) is { Success: true } item)
            {
                int indent = item.Groups[1].Value.Replace("\t", "  ").Length / 2;
                string marker = char.IsDigit(item.Groups[2].Value[0]) ? item.Groups[2].Value : "•";
                target.Inlines.Add(new Run(new string(' ', indent * 4) + marker + " "));
                AddInline(target.Inlines, item.Groups[3].Value, bold: false);
                continue;
            }
            AddInline(target.Inlines, line, bold: false);
        }
        if (streaming) target.Inlines.Add(new Run(" ▍") { Foreground = new SolidColorBrush(Color.FromArgb(0xB3, 0xFF, 0xFF, 0xFF)) });
    }

    private static void AddInline(InlineCollection inlines, string text, bool bold)
    {
        foreach (var part in InlineMarks().Split(text))
        {
            if (part.Length == 0) continue;
            if (part.Length > 4 && part.StartsWith("**", StringComparison.Ordinal) && part.EndsWith("**", StringComparison.Ordinal))
                inlines.Add(new Run(part[2..^2]) { FontWeight = FontWeights.SemiBold });
            else if (part.Length > 2 && part[0] == '`' && part[^1] == '`')
                inlines.Add(new Run(part[1..^1]) { FontFamily = CodeFont, FontSize = 13, Background = new SolidColorBrush(Color.FromArgb(0x26, 0xFF, 0xFF, 0xFF)) });
            else
                inlines.Add(new Run(part) { FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal });
        }
    }
}
