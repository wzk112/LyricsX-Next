import SwiftUI
import LyricsXCore

private struct LyricViewportVisibleKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var lyricViewportVisible: Bool {
        get { self[LyricViewportVisibleKey.self] }
        set { self[LyricViewportVisibleKey.self] = newValue }
    }
}

/// Geometry and text wrapping can move the same cue without changing its
/// index. Observe these together with browsing so a layout change cannot
/// first animate a cue and then cancel that animation in another callback.
struct MainLyricFollowInput: Equatable {
    struct Layout: Equatable {
        let viewport: CGSize
        let position: MainLyricPlacement
        let primaryFontSize: Double
        let translationFontSize: Double
        let showTranslation: Bool
        var showRomanization = false
        let fontName: String
        let conversion: String
    }
    let index: Int?
    let browsing: Bool
    let reduced: Bool
    let layout: Layout

    func policy(comparedTo previous: Self) -> (animated: Bool, force: Bool, returning: Bool)? {
        guard !browsing else { return nil }
        let reflow = layout != previous.layout || reduced != previous.reduced
        let returning = previous.browsing
        return (!reduced && !reflow, reflow || returning, returning)
    }
}

/// A line change and a browsing/visibility callback can arrive together. Only
/// one of them should retarget the scroll, and a seek must not sweep through
/// unmaterialized lazy rows on its way to the destination.
struct MainLyricFollowState {
    struct Request: Equatable {
        let index: Int?
        let duration: Double?
    }
    private var initialized = false
    private var index: Int?

    mutating func request(index next: Int?, lines: [LyricLine], animated: Bool, force: Bool = false,
                          returning: Bool = false) -> Request? {
        guard force || !initialized || next != index else { return nil }
        let sequential = initialized && index != nil && next == index.map { $0 + 1 }
        initialized = true
        index = next
        let duration: Double? = animated && returning ? 0.36
            : animated && sequential && !force ? LyricMotion.followResponse(lines: lines, index: next) : nil
        return Request(index: next, duration: duration)
    }
}

/// Distant rows have the same visual state. Their numeric distance changing on
/// every cue must not start another blur animation for every cached lazy row.
struct MainLyricRowAppearance: Equatable {
    let active: Bool
    let scale: Double
    let blur: Double
    let primaryOpacity: Double
    let translationOpacity: Double

    init(index: Int, current: Int?, browsing: Bool, reduced: Bool) {
        active = index == current
        let distance = min(3, abs(index - (current ?? 0)))
        scale = active ? 1 : 0.96
        blur = reduced || browsing || active ? 0 : min(2.05, Double(distance) * 0.48)
        primaryOpacity = active ? 1 : browsing ? 0.55 : distance <= 1 ? (index > (current ?? 0) ? 0.52 : 0.37) : 0.20
        translationOpacity = active ? 0.77 : (distance <= 1 ? 0.35 : 0.19)
    }
}

struct MainLyricRowMotion: ViewModifier {
    let appearance: MainLyricRowAppearance
    let duration: Double
    let reduced: Bool
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .environment(\.lyricViewportVisible, onScreen)
            .scaleEffect(appearance.scale, anchor: .leading)
            .blur(radius: appearance.blur)
            .animation(reduced || !onScreen ? nil : .timingCurve(0.22, 0, 0.18, 1, duration: duration), value: appearance)
            .transaction { transaction in
                // ScrollPosition's animation belongs to the scroll offset,
                // not to a newly materialized row's size or initial placement.
                transaction.animation = nil
                if reduced || !onScreen { transaction.disablesAnimations = true }
            }
            .onScrollVisibilityChange(threshold: 0.01) { onScreen = $0 }
    }
}

/// One scroll target per phrase, even if the file repeats the phrase at
/// every syllable. Keep all original cue indices for timing and seeking.
struct MainLyricRows {
    let starts: [LyricLine]
    let rowForCue: [Int]

    init(lines: [LyricLine], transform: (String) -> String) {
        var starts = [LyricLine](), rows = [Int]()
        var previous = ""
        for (i, line) in lines.enumerated() {
            let text = transform(line.text)
            if i == 0 || !LyricLinePresentation.grows(from: previous, to: text, interval: line.time - lines[i - 1].time) {
                starts.append(line)
            }
            rows.append(starts.count - 1)
            previous = text
        }
        self.starts = starts
        self.rowForCue = rows
    }

    func row(at cue: Int?) -> Int? {
        guard let cue, rowForCue.indices.contains(cue) else { return nil }
        return rowForCue[cue]
    }

    func range(of row: Int) -> ClosedRange<Int> {
        let end = row + 1 < starts.count ? starts[row + 1].id : rowForCue.count
        return starts[row].id...(end - 1)
    }

    // LyricsScrollContent is keyed by track and document. Recompute only
    // for a script conversion change, never for every position sample.
    @MainActor final class Cache {
        private var cached: (conversion: String, rows: MainLyricRows)?
        func rows(for doc: LyricsDocument, preferences: Preferences) -> MainLyricRows {
            if let cached, cached.conversion == preferences.conversion,
               cached.rows.rowForCue.count == doc.lines.count { return cached.rows }
            let rows = MainLyricRows(lines: doc.lines, transform: preferences.text)
            cached = (preferences.conversion, rows)
            return rows
        }
    }
}
