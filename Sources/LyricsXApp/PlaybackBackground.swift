import SwiftUI

enum MotionSurface {
    case window, fullScreen
    static func resolve(fullScreen: Bool, flow: Bool) -> Self? {
        if fullScreen { return .fullScreen }
        return flow ? .window : nil
    }
}

/// Integrate motion at the presentation cadence. A tap can report a peak in
/// one sample, but the light has a separate attack and a longer decay.
@MainActor final class BackgroundMotion {
    private var previous: Double?
    private(set) var time = 0.0
    private(set) var energy = 0.0
    private(set) var pulse = 0.0
    private(set) var bands = [Float](repeating: 0, count: WaveformSpectrumAnalyzer.bandCount)

    func pause() { previous = nil }

    func advance(now: Double, meter: RhythmMeter?) {
        defer { previous = now }
        guard let previous else { return }
        // Avoid a large jump after a dropped frame while retaining the 24 Hz
        // low-power cadence. A resumed timeline starts with a fresh anchor.
        let dt = min(1.0 / 20, max(0, now - previous))
        let beat = meter?.pulse ?? 0
        pulse += (beat - pulse) * (1 - exp(-dt / (beat > pulse ? 0.09 : 0.21)))
        energy += ((meter?.energy ?? 0) - energy) * (1 - exp(-dt / 0.14))
        let blend = Float(1 - exp(-dt / 0.11))
        for i in bands.indices {
            bands[i] += ((meter?.bands[i] ?? 0) - bands[i]) * blend
        }
        time += dt * (1 + 0.23 * energy + 0.35 * pulse)
    }
}

/// Only timing and the optional audio reader are shared. The window never
/// renders a stage field, including on the way out of native full screen.
struct PlaybackBackground: View {
    let model: AppModel
    let surface: MotionSurface
    private var meter: RhythmMeter { model.rhythmMeter }
    @State private var motion = BackgroundMotion()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = model.preferences
        let allowsMotion = !p.reduceMotion && !reduced
        let active = model.mainWindowVisible && model.session.isPlaying && allowsMotion
            && !model.showSearch && !model.showLibrary
        let paced = p.musicReactive && active
        let full = surface == .fullScreen
        let rate = ProcessInfo.processInfo.isLowPowerModeEnabled ? 24.0 : (full ? 60.0 : 30.0)
        let theme = p.artworkTheme
        let style = full ? p.stageStyle : .aurora
        let palette = StagePalette(style: style, theme: full && p.stageFollowsCover ? theme : nil)
        ZStack {
            TimelineView(.animation(minimumInterval: 1 / rate, paused: !active)) { _ in
                let _ = active ? motion.advance(now: ProcessInfo.processInfo.systemUptime, meter: paced ? meter : nil) : motion.pause()
                if full {
                    ZStack {
                        palette.base
                        StageField(style: style, time: motion.time, energy: motion.energy, pulse: motion.pulse,
                                   bands: motion.bands, palette: palette)
                            .id(palette).transition(.opacity)
                    }
                    .animation(allowsMotion ? .easeInOut(duration: 0.85) : nil, value: palette)
                } else {
                    let theme = theme ?? .neutral
                    ZStack {
                        WindowCoverLight(theme: theme, time: motion.time, energy: motion.energy, pulse: motion.pulse)
                            .id(theme.palette).transition(.opacity)
                    }
                    .opacity(scheme == .dark ? 0.60 : 0.32)
                    .animation(allowsMotion ? .easeInOut(duration: 0.85) : nil, value: theme.palette)
                }
            }
            if paced, let player = model.session.track?.playerID,
               player != "lyricsx.demo", player != "guide-demo" {
                RhythmReader(model: model, meter: meter).frame(width: 0, height: 0).clipped().id(model.rhythmRetry)
            }
        }
        .onChange(of: active) { _, _ in motion.pause() }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The light spreads beyond the cover on a beat. Keep the brightest stops
/// around the edges so the lyric column retains its contrast.
struct WindowLightPose {
    let radius, drift, rim: Double

    init(energy: Double, pulse: Double) {
        radius = 0.38 + 0.14 * energy + 0.29 * pulse
        drift = 0.035 * energy + 0.11 * pulse
        rim = 0.13 + 0.17 * energy + 0.54 * pulse
    }
}

struct WindowCoverLight: View {
    let theme: ArtworkTheme
    let time, energy, pulse: Double
    var body: some View {
        let main = LyricTypography.color(theme.palette.first ?? theme.accent)
        let accent = LyricTypography.color(theme.palette.dropFirst().first ?? theme.sung)
        let pose = WindowLightPose(energy: energy, pulse: pulse)
        Canvas { context, size in
            let w = size.width, h = size.height, phase = time * 0.16
            let bounds = Path(CGRect(origin: .zero, size: size))
            func light(_ color: Color, x: Double, y: Double, radius: Double, strength: Double) {
                context.fill(bounds, with: .radialGradient(Gradient(colors: [color.opacity(strength), .clear]),
                    center: CGPoint(x: w * x, y: h * y), startRadius: 0, endRadius: max(w, h) * radius))
            }
            light(main, x: 0.16 + 0.14 * sin(phase) + pose.drift, y: 0.51 + 0.20 * cos(phase * 0.81) - pose.drift,
                  radius: pose.radius, strength: 0.66 + 0.24 * pulse)
            light(accent, x: 0.86 + 0.13 * cos(phase * 0.69) - pose.drift, y: 0.97 + 0.08 * sin(phase),
                  radius: pose.radius * 0.87, strength: 0.45 + 0.20 * energy + 0.19 * pulse)
            light(accent, x: 0.13 + 0.17 * cos(phase * 1.13), y: 0.06 - pose.drift * 0.5,
                  radius: pose.radius * 0.67, strength: pose.rim)
        }
    }
}
