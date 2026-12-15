import Foundation
import LyricsXCore

/// Display-only. No generated text goes into the lyric file, search ranking or translations.
@MainActor enum LyricReadings {
    private struct Key: Hashable {
        let text, roman, ruby: String
    }
    private static var cache: [Key: String] = [:]

    static func reading(_ line: LyricLine) -> String? {
        for tag in ["ttml-romanization", "roma"] {
            if let value = line.attachments[tag]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty, value != line.text { return value }
        }
        guard line.text.utf8.count <= 4096 else { return nil }
        let key = Key(text: line.text, roman: line.attachments["ro"] ?? "", ruby: line.attachments["fu"] ?? "")
        if let cached = cache[key] { return cached.isEmpty ? nil : cached }
        let result = resolve(key)
        if cache.count >= 2048 { cache.removeAll(keepingCapacity: true) }
        cache[key] = result ?? ""
        return result
    }

    private static func resolve(_ key: Key) -> String? {
        let annotated = !key.roman.isEmpty ? key.roman : key.ruby
        var text = key.text
        if !annotated.isEmpty {
            let letters = Array(text)
            var output = "", cursor = 0
            for match in annotated.matches(of: /<([^,<>]+),(\d+),(\d+)>/) {
                guard let a = Int(match.2), let b = Int(match.3),
                      a >= cursor, a < b, b <= letters.count else { continue }
                output += String(letters[cursor..<a]) + String(match.1)
                cursor = b
            }
            if cursor > 0 { text = output + String(letters[cursor...]) }
        }
        let japanese = text.unicodeScalars.contains { (0x3040...0x30ff).contains($0.value) }
        let korean = text.unicodeScalars.contains { (0xac00...0xd7a3).contains($0.value) }
        if japanese {
            // Use the Japanese dictionary, never read unannotated kanji as Mandarin.
            let source = text as CFString
            let range = CFRangeMake(0, CFStringGetLength(source))
            let tokenizer = CFStringTokenizerCreate(nil, source, range, kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
            var parts = [String]()
            while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
                if let part = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                    parts.append(part)
                }
            }
            // macOS sometimes ends a token at a small っ (e.g. tado~tsu te).
            // Join that boundary before exposing the phonetic text.
            if !parts.isEmpty {
                return parts.joined(separator: " ")
                    .replacing(/~tsu ([bcdfghjklmnpqrstvwxyz])/) { String($0.1) + String($0.1) }
                    .replacingOccurrences(of: "~tsu", with: "")
                    .replacingOccurrences(of: "~", with: "")
            }
        }
        if korean { return text.applyingTransform(.toLatin, reverse: false) }
        return text != key.text ? text : nil
    }
}

extension Preferences {
    func lyricSubtitles(_ line: LyricLine) -> (reading: String?, translation: String?) {
        let reading = showRomanization ? LyricReadings.reading(line) : nil
        let translation = showTranslation && line.hasTranslation ? line.translation.map(text) : nil
        return (reading, translation == reading || translation == text(line.text) ? nil : translation)
    }

    func overlaySubtitle(_ line: LyricLine) -> String? {
        let (reading, translation) = lyricSubtitles(line)
        guard let reading else { return translation }
        if let translation, reading.count + translation.count <= 54,
           overlayLayoutWidth >= 520 { return reading + "\n" + translation }
        return reading
    }
}
