import SwiftUI
import LyricsXCore

enum LyricMotion {
    static let response = 0.82
    static let fastResponse = 0.21
    static let damping = 0.86
    static let arrivalCurve = UnitCurve.bezier(startControlPoint: .init(x: 0.22, y: 0), endControlPoint: .init(x: 0.18, y: 1))
    static let overlayArrivalCurve = UnitCurve.bezier(startControlPoint: .init(x: 0.28, y: 0), endControlPoint: .init(x: 0.30, y: 1))
    static var animation: Animation { .spring(response: response, dampingFraction: damping, blendDuration: 0.2) }

    /// A one-second line can still start with twelve rapid syllables.
    /// Count distinct timed attacks, ignoring punctuation and parallel cues.
    static func hasFastOpening(_ line: LyricLine) -> Bool {
        guard line.words.count >= 4 else { return false }
        var count = 0, last = -Double.infinity
        for cue in line.words.prefix(12) {
            guard cue.start <= line.time + 0.46 else { break }
            guard cue.end > cue.start, cue.start > last, cue.start >= line.time - 0.05,
                  cue.text.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
            count += 1
            if count == 4 { return true }
            last = cue.start
        }
        return false
    }

    static func followResponse(lines: [LyricLine], index: Int?) -> Double {
        guard let index, lines.indices.contains(index) else { return response }
        let limit = hasFastOpening(lines[index]) ? fastResponse : response
        guard lines.indices.contains(index + 1) else { return limit }
        return min(limit, max(0.025, (lines[index + 1].time - lines[index].time) * 0.8))
    }

    static func following(lines: [LyricLine], index: Int?) -> Animation {
        let duration = followResponse(lines: lines, index: index)
        return .spring(response: duration, dampingFraction: damping, blendDuration: min(0.2, duration * 0.25))
    }

    struct Frame: Equatable, Sendable {
        var offset = 0.0
        var blur = 0.0
        var opacity = 1.0
    }
}

/// A cancelled arrival must return to its resting frame. An old completion
/// cannot stop a newer track's arrival, even in the same run-loop turn.
struct LyricArrivalClock {
    private(set) var startedAt: Double?
    private(set) var duration = 0.84
    mutating func start(at time: Double, duration: Double = 0.84) { startedAt = time; self.duration = max(0.025, duration) }
    mutating func cancel() { startedAt = nil }
    mutating func finish(_ token: Double?) {
        if let token, token == startedAt { cancel() }
    }
    func frame(at now: Double, blurRadius: Double = 2.65) -> LyricMotion.Frame {
        guard let startedAt else { return .init() }
        var frame = LyricLinePresentation(start: startedAt, duration: duration, stablePrefixCount: 0, layoutTail: "").frame(at: now)
        frame.blur *= max(0, blurRadius) / 2.65
        return frame
    }
    func finishedToken(at now: Double) -> Double? {
        guard let startedAt, now - startedAt >= duration else { return nil }
        return startedAt
    }
}

private struct LyricArrival<Trigger: Equatable & Sendable>: ViewModifier {
    let trigger: Trigger
    let reduced: Bool
    let distance: Double
    let duration: Double
    let blurred: Bool
    let blurRadius: Double
    var visible: () -> Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @State private var clock = LyricArrivalClock()
    @State private var displayedTrigger: Trigger?

    func body(content: Content) -> some View {
        // An idle arrival has no drawing work to suspend. Subscribing its
        // entire scroll content to window visibility would rebuild the lyric
        // viewport just as the main window closes. Read visibility only while
        // an arrival is running; a new trigger checks the current value below.
        let visible = clock.startedAt == nil || visible()
        let motionReduced = reduced || systemReduced
        let presentation = clock
        return LyricRenderTimeline(running: presentation.startedAt != nil && !motionReduced && visible,
                            sampledTime: ProcessInfo.processInfo.systemUptime,
                            preciseTime: { ProcessInfo.processInfo.systemUptime }) { now in
            let frame = motionReduced ? LyricMotion.Frame() : presentation.frame(at: now, blurRadius: blurRadius)
            content.offset(y: frame.offset * distance / 10).blur(radius: blurred ? frame.blur : 0).opacity(frame.opacity)
                .onChange(of: clock.finishedToken(at: now)) { _, token in clock.finish(token) }
        }
        .onChange(of: trigger, initial: true) { _, value in
            let first = displayedTrigger == nil
            displayedTrigger = value
            if first || motionReduced || !self.visible() { clock.cancel() } else { clock.start(at: ProcessInfo.processInfo.systemUptime, duration: duration) }
        }
        .onChange(of: visible) { _, value in if !value { clock.cancel() } }
        .onChange(of: motionReduced) { _, value in if value { clock.cancel() } }
        .task(id: clock.startedAt) {
            guard let token = clock.startedAt else { return }
            let remaining = max(0, token + clock.duration - ProcessInfo.processInfo.systemUptime)
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            clock.finish(token)
        }
        .onDisappear { clock.cancel() }
    }
}

extension View {
    func lyricArrival(trigger: some Equatable & Sendable, reduced: Bool, distance: Double = 12,
                      duration: Double = 0.84, blurred: Bool = true, blurRadius: Double = 2.65,
                      visible: @escaping () -> Bool = { true }) -> some View {
        modifier(LyricArrival(trigger: trigger, reduced: reduced, distance: distance,
                             duration: duration, blurred: blurred, blurRadius: blurRadius, visible: visible))
    }
}
