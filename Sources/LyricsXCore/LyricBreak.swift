import Foundation

public struct LyricBreak: Equatable, Sendable {
    public enum Kind: String, Sendable { case intro = "前奏", interlude = "间奏", next = "下句" }
    public let kind: Kind
    public let seconds: Int
    public let nextIndex: Int
    public var label: String { "\(kind.rawValue)  ·  \(seconds) 秒" }
}

/// Index once per document. Empty timed markers and explicit ends carry
/// stronger evidence than the distance between two line starts.
struct BreakIndex {
    private struct Span {
        let start, end: Double
        let next: Int
        let kind: LyricBreak.Kind
    }
    private var spans: [Span] = []
    init(_ document: LyricsDocument?) {
        guard let document, document.isSynced, !document.isLikelyInstrumentalPlaceholder else { return }
        let dots = CharacterSet(charactersIn: ".·•…⋯・。♪♫♬").union(.whitespacesAndNewlines)
        var previous: LyricLine?
        var marker: Double?
        var lastSung = 0.0
        for (index, line) in document.lines.enumerated() {
            if line.text.trimmingCharacters(in: dots).isEmpty {
                if marker == nil { marker = line.time }
                continue
            }
            defer {
                previous = line
                marker = nil
                lastSung = max(lastSung, line.words.map(\.end).filter(\.isFinite).max() ?? 0)
            }
            let end = line.time
            guard let previous else {
                if end >= 6 { spans.append(.init(start: 0, end: end, next: index, kind: .intro)) }
                continue
            }
            guard end - previous.time >= 6 else { continue }
            let ranges = previous.wordTimingRanges
            let complete = ranges.last.map {
                previous.text[$0.range.upperBound...].trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines)).isEmpty
            } == true && previous.attachments["estimated-tail"] == nil
            let explicit = previous.attachments["ttml-end-seconds"].flatMap(Double.init)
            let known = [marker, explicit, complete ? lastSung : nil].compactMap { $0 }.filter { $0 > previous.time }.max()
            if let known {
                let start = max(lastSung, known)
                if end - start >= 6 {
                    spans.append(.init(start: start, end: end, next: index, kind: .interlude))
                }
            } else if end - previous.time >= 14, lastSung <= end - 4 {
                // A plain LRC only proves when the next line starts.
                spans.append(.init(start: end - 4, end: end, next: index, kind: .next))
            }
        }
    }
    func cue(at time: Double) -> LyricBreak? {
        guard time.isFinite else { return nil }
        var lo = 0, hi = spans.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if spans[mid].end <= time { lo = mid + 1 } else { hi = mid }
        }
        guard lo < spans.count, time >= spans[lo].start else { return nil }
        let span = spans[lo], seconds = ceil(span.end - time)
        guard seconds > 0, seconds <= 86_400 else { return nil }
        return .init(kind: span.kind, seconds: Int(seconds), nextIndex: span.next)
    }
}
