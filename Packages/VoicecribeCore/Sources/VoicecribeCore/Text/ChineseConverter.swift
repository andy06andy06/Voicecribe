import Foundation

/// 簡體中文轉繁體中文（台灣字形），結果與 OpenCC 的 s2tw 設定相同。
/// 資料檔 s2tw.txt 由 scripts/opencc/build_s2tw.py 從 OpenCC 的詞典產生。
///
/// 轉換規則（和 OpenCC 一致）：
/// 1. 先把 CJK 相容表意文字換成一般字（normalize）。
/// 2. 由左到右找最長的詞組（phrases）。匹配到的詞組自成一段；
///    沒匹配到的字逐字查單字表（characters），連續的這種字合成一段。
/// 3. 每一段的結果再用台灣字形表（variants）做最長優先的替換。
///
/// 全部以 Unicode scalar 為單位處理，避免 Swift 的 Character（字素叢集）把多個字元合在一起。
public final class ChineseConverter: Sendable {
    public enum LoadError: Error, LocalizedError {
        case missingResource
        case invalidFormat(String)

        public var errorDescription: String? {
            switch self {
            case .missingResource: return "找不到內建的簡轉繁資料（s2tw.txt）。"
            case .invalidFormat(let reason): return "簡轉繁資料格式錯誤：\(reason)"
            }
        }
    }

    private static let bundled: Result<ChineseConverter, Error> = Result {
        guard let url = Bundle.module.url(forResource: "s2tw", withExtension: "txt") else {
            throw LoadError.missingResource
        }
        return try ChineseConverter.parse(String(contentsOf: url, encoding: .utf8))
    }

    /// 內建的簡體 → 繁體（台灣字形）轉換器。第一次使用時載入，可以先在背景呼叫 `preload()`。
    public static func simplifiedToTaiwan() throws -> ChineseConverter {
        try bundled.get()
    }

    /// 在背景先載入資料，避免第一次轉換時延遲。
    public static func preload() {
        DispatchQueue.global(qos: .utility).async {
            _ = try? simplifiedToTaiwan()
        }
    }

    private let normalize: [UInt32: String]
    private let phrases: [String: String]
    private let characters: [UInt32: String]
    private let variants: [String: String]
    private let phraseStarts: Set<UInt32>
    private let variantStarts: Set<UInt32>
    private let maxPhraseLength: Int
    private let maxVariantLength: Int

    private init(
        normalize: [UInt32: String],
        phrases: [String: String],
        characters: [UInt32: String],
        variants: [String: String]
    ) {
        self.normalize = normalize
        self.phrases = phrases
        self.characters = characters
        self.variants = variants
        let phraseIndex = Self.index(phrases)
        phraseStarts = phraseIndex.starts
        maxPhraseLength = phraseIndex.maxLength
        let variantIndex = Self.index(variants)
        variantStarts = variantIndex.starts
        maxVariantLength = variantIndex.maxLength
    }

    /// 讀取 s2tw.txt 格式的資料。
    public static func parse(_ data: String) throws -> ChineseConverter {
        var sections: [String: [String: String]] = [:]
        var current: String?

        for rawLine in data.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.hasSuffix("\r") ? rawLine.dropLast() : rawLine
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                let name = String(line.dropFirst().dropLast())
                if sections[name] == nil { sections[name] = [:] }
                current = name
                continue
            }
            guard let sectionName = current else {
                throw LoadError.invalidFormat("資料出現在區段標題之前")
            }
            let key: String
            let value: String
            if let tab = line.firstIndex(of: "\t") {
                key = String(line[..<tab])
                value = String(line[line.index(after: tab)...])
            } else {
                key = String(line)
                value = key
            }
            if sections[sectionName]?[key] == nil {
                sections[sectionName]?[key] = value
            }
        }

        func section(_ name: String) throws -> [String: String] {
            guard let table = sections[name] else {
                throw LoadError.invalidFormat("缺少 [\(name)] 區段")
            }
            return table
        }

        func singleScalarTable(_ name: String) throws -> [UInt32: String] {
            var result: [UInt32: String] = [:]
            for (key, value) in try section(name) {
                let scalars = key.unicodeScalars
                guard scalars.count == 1, let scalar = scalars.first else {
                    throw LoadError.invalidFormat("[\(name)] 的來源必須是單一字元：\(key)")
                }
                result[scalar.value] = value
            }
            return result
        }

        let normalize = try singleScalarTable("normalize")
        let phrases = try section("phrases")
        let characters = try singleScalarTable("characters")
        let variants = try section("variants")
        return ChineseConverter(normalize: normalize, phrases: phrases, characters: characters, variants: variants)
    }

    /// 把簡體中文轉成繁體中文（台灣字形）。非中文的部分保持不變。
    public func convert(_ text: String) -> String {
        if text.isEmpty { return text }

        var source: [Unicode.Scalar] = []
        source.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if let replaced = normalize[scalar.value] {
                source.append(contentsOf: replaced.unicodeScalars)
            } else {
                source.append(scalar)
            }
        }

        var output = String.UnicodeScalarView()
        var run: [Unicode.Scalar] = []
        var i = 0
        while i < source.count {
            if let match = longestMatch(in: phrases, starts: phraseStarts, maxLength: maxPhraseLength, source, at: i) {
                if !run.isEmpty {
                    appendVariants(run, to: &output)
                    run.removeAll(keepingCapacity: true)
                }
                appendVariants(Array(match.value.unicodeScalars), to: &output)
                i += match.length
            } else {
                if let converted = characters[source[i].value] {
                    run.append(contentsOf: converted.unicodeScalars)
                } else {
                    run.append(source[i])
                }
                i += 1
            }
        }
        if !run.isEmpty {
            appendVariants(run, to: &output)
        }
        return String(output)
    }

    /// 同上，但 `terms` 裡的詞（字典詞彙）照原樣保留。
    /// 例如字典有「范語彤」時，不會再把姓氏「范」轉成「範」。
    public func convert(_ text: String, keeping terms: [String]) -> String {
        // 長的詞先比對，「台積電子」才不會只保留「台積」
        let pattern = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        guard !pattern.isEmpty, let regex = try? NSRegularExpression(pattern: pattern) else { return convert(text) }

        let source = text as NSString
        var output = ""
        var end = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            output += convert(source.substring(with: NSRange(location: end, length: match.range.location - end)))
            output += source.substring(with: match.range)
            end = match.range.location + match.range.length
        }
        return output + convert(source.substring(from: end))
    }

    /// 對一段文字套用台灣字形（最長優先）。
    private func appendVariants(_ segment: [Unicode.Scalar], to output: inout String.UnicodeScalarView) {
        var i = 0
        while i < segment.count {
            if let match = longestMatch(in: variants, starts: variantStarts, maxLength: maxVariantLength, segment, at: i) {
                output.append(contentsOf: match.value.unicodeScalars)
                i += match.length
            } else {
                output.append(segment[i])
                i += 1
            }
        }
    }

    private func longestMatch(
        in table: [String: String],
        starts: Set<UInt32>,
        maxLength: Int,
        _ text: [Unicode.Scalar],
        at index: Int
    ) -> (length: Int, value: String)? {
        guard starts.contains(text[index].value) else { return nil }
        var length = min(maxLength, text.count - index)
        while length >= 1 {
            var key = String.UnicodeScalarView()
            key.append(contentsOf: text[index..<(index + length)])
            if let value = table[String(key)] {
                return (length: length, value: value)
            }
            length -= 1
        }
        return nil
    }

    private static func index(_ table: [String: String]) -> (starts: Set<UInt32>, maxLength: Int) {
        var starts = Set<UInt32>()
        var maxLength = 0
        for key in table.keys {
            let scalars = key.unicodeScalars
            guard let first = scalars.first else { continue }
            starts.insert(first.value)
            maxLength = max(maxLength, scalars.count)
        }
        return (starts: starts, maxLength: maxLength)
    }
}
