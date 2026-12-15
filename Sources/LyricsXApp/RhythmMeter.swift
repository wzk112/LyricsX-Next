import SwiftUI

/// Energy envelope and positive spectral flux. No tempo assumption or stored PCM.
@MainActor final class RhythmMeter {
    private(set) var pulse = 0.0
    private(set) var energy = 0.0
    private(set) var bands = [Float](repeating: 0, count: WaveformSpectrumAnalyzer.bandCount)
    private var lastSample: Double?
    private var lastOnset = -1.0
    private var floor = 0.0

    func reset() {
        lastSample = nil
        lastOnset = -1
        pulse = 0
        energy = 0
        floor = 0
        bands = Array(repeating: 0, count: bands.count)
    }

    func consume(_ input: [Float], now: Double) {
        guard input.count == bands.count, input.allSatisfy(\.isFinite) else { return }
        let dt = min(0.2, max(0, now - (lastSample ?? now - 1 / 30)))
        lastSample = now
        // A kick may only occupy one or two bins. Measure its attack before
        // averaging across the spectrum, but reject quiet background noise.
        let bass = input.prefix(8)
        let low = Double(bass.reduce(0, +)) / Double(bass.count)
        let peak = Double(bass.max() ?? 0)
        let level = 0.42 * low + 0.30 * peak + 0.28 * Double(input.reduce(0, +)) / Double(input.count)
        let blend = Float(1 - exp(-dt / 0.068))
        var flux = 0.0, kick = 0.0
        for i in input.indices {
            let rise = Double(max(0, input[i] - bands[i]))
            if i < bass.count { kick = max(kick, rise) }
            flux += rise
            bands[i] += (input[i] - bands[i]) * blend
        }
        let onset = max(flux / Double(input.count), kick * 0.48)
        let threshold = max(0.018, floor * 1.45)
        pulse *= exp(-dt / 0.145)
        if now - lastOnset >= 0.16, onset > threshold, peak > 0.055 {
            pulse = max(pulse, min(1, 0.28 + (onset - threshold) * 9))
            lastOnset = now
        }
        floor += (onset - floor) * (1 - exp(-dt / 0.48))
        let target = min(1, level * 2.1)
        energy += (target - energy) * (1 - exp(-dt / (target > energy ? 0.06 : 0.18)))
    }
}

/// Use the same route recovery, permission handling and lifecycle as the overlay.
/// Meter-only mode skips all waveform path drawing during playback.
struct RhythmReader: NSViewRepresentable {
    let model: AppModel
    let meter: RhythmMeter
    func makeNSView(context: Context) -> OverlayWaveformView {
        let view = OverlayWaveformView(frame: .zero)
        view.meter = meter
        view.onStatusChange = { [weak model] message in
            Task { @MainActor in model?.rhythmStatus = message }
        }
        return view
    }
    func updateNSView(_ view: OverlayWaveformView, context: Context) {
        view.configure(enabled: model.preferences.musicReactive, visible: model.mainWindowVisible,
            playing: model.session.isPlaying, reducedMotion: model.preferences.reduceMotion,
            bundleID: model.session.track?.playerID, style: .monochrome, lightGlass: false,
            theme: nil, frameRateLimit: 30, trackRevision: model.session.trackRevision)
    }
    static func dismantleNSView(_ view: OverlayWaveformView, coordinator: ()) {
        view.onStatusChange = nil
        view.stop()
    }
}
