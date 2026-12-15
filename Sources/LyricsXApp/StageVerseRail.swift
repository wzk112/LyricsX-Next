import SwiftUI
import LyricsXCore

/// A monotone ease with zero speed at both endpoints. A higher power
/// peaks earlier, leaving more time for the last few points of travel.
enum StageCurve {
    static func ease(_ progress: Double, power: Double) -> Double {
        let t = min(1, max(0, progress))
        return 1 - (1 + power * t) * pow(1 - t, power)
    }
    static func soft(_ progress: Double) -> Double {
        LyricEmphasisFrame.smoother(progress)
    }
}

struct StagePose {
    var scale = 1.0
    var opacity = 1.0
    var blur = 0.0
    var reading = 1.0
    var translation = 1.0
    var offset = 0.0
    var subtitle: Double { max(reading, translation) }

    static func sample(role: Int, progress t: Double, style: StageStyle, compact: Bool,
                       timed: Bool, reduced: Bool) -> Self {
        let tide = style == .tide
        let preview = style == .orbit ? 0.57 : tide ? 0.55 : 0.51
        let past = tide ? 0.32 : 0.0
        let dim = timed ? 0.78 : 0.49
        if compact {
            let incoming = StageCurve.ease((t - 0.12) / 0.88, power: 3.6)
            let outgoing = StageCurve.soft(t / 0.54)
            if role == 0 {
                return .init(opacity: incoming, reading: incoming, translation: incoming, offset: 7 * (1 - incoming))
            }
            return .init(opacity: role == -1 ? 1 - outgoing : 0, offset: -5 * outgoing)
        }
        let growth = StageCurve.ease(t, power: style == .orbit ? 3.6 : 3.1)
        let release = StageCurve.ease(t, power: 4.4)
        let sharp = StageCurve.soft(t / 0.59)
        let haze = reduced ? 0 : 0.65
        switch role {
        case 0:
            return .init(scale: preview + (1 - preview) * growth,
                         opacity: dim + (1 - dim) * sharp, blur: haze * (1 - sharp),
                         reading: StageCurve.ease((t - 0.13) / 0.76, power: 2.8),
                         translation: StageCurve.ease((t - 0.21) / 0.79, power: 2.65))
        case -1:
            let fade = StageCurve.soft(t / (tide ? 0.77 : 0.65))
            let subtitle = 1 - StageCurve.soft(t / 0.39)
            return .init(scale: 1 - (1 - preview) * release, opacity: 1 - (1 - past) * fade,
                         blur: haze * 1.6 * fade, reading: subtitle, translation: subtitle)
        case 1:
            let enter = StageCurve.ease((t - 0.40) / 0.60, power: 2.6)
            return .init(scale: preview, opacity: dim * enter, blur: haze, reading: 0, translation: 0,
                         offset: 13 * (1 - enter))
        default:
            let exit = StageCurve.soft(t / 0.5)
            return .init(scale: preview, opacity: past * (1 - exit), blur: haze * 1.6,
                         reading: 0, translation: 0, offset: -9 * exit)
        }
    }
}

/// A single short-lived presentation clock keeps the text, translations
/// and surrounding spacing in phase, even when a frame is missed.
struct StageVerseRail<Row: View>: View {
    let lines: [LyricLine]
    let index: Int
    let style: StageStyle
    let reduced: Bool
    @ViewBuilder let row: (Int, Bool, StagePose) -> Row
    @State private var step: Step?
    @State private var displayed: Int?

    private struct Step: Equatable {
        let start, duration: Double
        let fromRapid: Bool
    }

    var body: some View {
        let focus = displayed.flatMap { lines.indices.contains($0) ? $0 : nil } ?? index
        let move = reduced ? nil : step
        TimelineView(.animation(paused: move == nil)) { _ in
            let t = move.map { min(1, max(0, (ProcessInfo.processInfo.systemUptime - $0.start) / $0.duration)) } ?? 1
            scene(focus: focus, progress: t, fromRapid: move?.fromRapid == true)
        }
        .onChange(of: index, initial: true) { old, new in
            let duration = StageHandoff.duration(lines: lines, from: old, to: new, reduced: reduced)
            displayed = new
            step = duration.map { Step(start: ProcessInfo.processInfo.systemUptime, duration: $0,
                                       fromRapid: StageHandoff.isRapid(lines: lines, index: old)) }
        }
        .task(id: step) {
            guard let step else { return }
            do { try await Task.sleep(for: .seconds(step.duration)) } catch { return }
            if self.step == step { self.step = nil }
        }
    }
    /// A pure sample is also useful when scrubbing or rendering a preview.
    func scene(focus: Int, progress t: Double, fromRapid: Bool) -> some View {
        let compact = StageHandoff.isRapid(lines: lines, index: focus)
        let before = compact ? (t < 1 ? 1 : 0) : (t < 1 ? 2 : 1)
        let range = max(0, focus - before)..<min(lines.count, focus + (compact ? 1 : 2))
        let travel = StageCurve.ease(t, power: style == .tide ? 2.85 : style == .orbit ? 3.9 : 3.45)
        return VerseRailLayout(focus: focus, travel: compact ? 1 : travel, compact: compact) {
            ForEach(range, id: \.self) { i in
                let role = i - focus
                let timed = role >= 0 && !compact && lines[i].hasWordTiming
                let pose = StagePose.sample(role: role, progress: t, style: style,
                                            compact: compact, timed: timed, reduced: reduced)
                let reenter = fromRapid && !compact
                let reveal = reenter && role == 0 ? StageCurve.soft(t / 0.46) : 1
                let visible = pose.opacity * reveal > 0.001 && !AppModel.isLyricGap(lines[i].text)
                    && !(reenter && role == -2)
                row(i, role == 0, pose)
                    .scaleEffect(pose.scale)
                    .opacity(visible ? pose.opacity * reveal : 0)
                    .blur(radius: pose.blur)
                    .offset(y: pose.offset)
                    .allowsHitTesting(visible && (role == 0 || t >= 1))
                    .accessibilityHidden(!visible || role != 0 && t < 1)
                    .layoutValue(key: VerseSlot.self, value: .init(index: i, pose: pose))
            }
        }
    }
}

enum StageHandoff {
    // During a rapid sequence keep the active line centered. Including the
    // first slow line after the burst avoids a last large zoom on exit.
    static func isRapid(lines: [LyricLine], index: Int) -> Bool {
        guard lines.indices.contains(index) else { return false }
        return LyricMotion.hasFastOpening(lines[index])
            || (index > 0 && lines[index].time - lines[index - 1].time < 0.65)
            || (index + 1 < lines.count && lines[index + 1].time - lines[index].time < 0.65)
    }
    static func duration(lines: [LyricLine], from: Int, to: Int, reduced: Bool) -> Double? {
        guard !reduced, lines.indices.contains(from), to == from + 1, lines.indices.contains(to) else { return nil }
        let rapid = isRapid(lines: lines, index: to)
        guard lines.indices.contains(to + 1) else { return rapid ? 0.14 : 0.54 }
        let gap = lines[to + 1].time - lines[to].time
        guard gap > 0.12 else { return nil }
        return rapid ? min(0.14, gap * 0.34) : min(0.54, gap * 0.52)
    }
}

extension VerticalAlignment {
    private enum PrimaryBottom: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context.height }
    }
    static let stagePrimaryBottom = VerticalAlignment(PrimaryBottom.self)
}

private struct VerseSlot: LayoutValueKey {
    let index: Int
    let pose: StagePose
    static let defaultValue = VerseSlot(index: 0, pose: .init())
}

/// Measure both neighboring blocks at their instantaneous scale. The
/// subtitle progressively takes up space, so the main title never snaps
/// when the second language fades in or out.
private struct VerseRailLayout: Layout {
    let focus: Int
    let travel: Double
    let compact: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offer = ProposedViewSize(width: bounds.width, height: bounds.height * 0.58)
        guard let current = subviews.firstIndex(where: { $0[VerseSlot.self].index == focus }) else { return }
        let gap = max(18, bounds.height * 0.064)
        var halves = [Double](), corrections = [Double]()
        for item in subviews {
            let pose = item[VerseSlot.self].pose
            let dims = item.dimensions(in: offer)
            let hidden = max(0, dims.height - dims[.stagePrimaryBottom]) * (1 - pose.subtitle)
            halves.append((dims.height - hidden) * pose.scale / 2)
            corrections.append(hidden * pose.scale / 2)
        }
        var centers = Array(repeating: bounds.midY, count: subviews.count)
        if !compact {
            for i in subviews.indices.dropFirst() {
                centers[i] = centers[i - 1] + halves[i - 1] + gap + halves[i]
            }
        }
        let delta = current > 0 ? centers[current] - centers[current - 1] : 0
        let shift = bounds.midY - centers[current] + delta * (1 - travel)
        for i in subviews.indices {
            subviews[i].place(at: CGPoint(x: bounds.midX, y: centers[i] + shift + corrections[i]),
                              anchor: .center, proposal: offer)
        }
    }
}
