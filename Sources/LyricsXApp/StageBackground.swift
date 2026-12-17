import SwiftUI

enum StageStyle: String, CaseIterable, Identifiable {
    case aurora, orbit, tide
    var id: String { rawValue }
    var title: String {
        switch self { case .aurora: "极光"; case .orbit: "星轨"; case .tide: "潮汐" }
    }
}

/// Keep the shadow, two lights and filament in the same cover family.
/// A monochrome image has no reliable hue, so retain the style's palette.
struct StagePalette: Hashable {
    let base, first, second, filament: Color
    let style: StageStyle

    init(style: StageStyle, theme: ArtworkTheme?) {
        self.style = style
        if let theme, !theme.palette.isEmpty {
            let key = LyricTypography.color(theme.accent)
            let a = LyricTypography.color(theme.palette[0])
            let b = LyricTypography.color(theme.palette.dropFirst().first ?? theme.accent)
            base = key.mix(with: .black, by: 0.86)
            first = a.mix(with: .black, by: 0.22)
            second = b.mix(with: .white, by: 0.14)
            filament = LyricTypography.color(theme.palette.dropFirst(2).first ?? theme.secondaryAccent)
                .mix(with: .white, by: 0.47)
        } else {
            let colors: [String] = switch style {
            case .aurora: ["171229", "8A4DEE", "FF7968", "FEBC88"]
            case .orbit: ["080E23", "283DA4", "50CCEA", "CEB5FF"]
            case .tide: ["071C29", "147F94", "45EDD5", "7C9BFF"]
            }
            base = LyricTypography.color(colors[0])
            first = LyricTypography.color(colors[1])
            second = LyricTypography.color(colors[2])
            filament = LyricTypography.color(colors[3])
        }
    }
}

/// Warped phase changes velocity without a loop boundary or a direction
/// reversal. The outer lights lag the luminous core on a separate clock.
struct StageFlow {
    let phase, wake, beat: Double
    init(time: Double, pulse: Double, style: StageStyle) {
        let speed = switch style {
        case .aurora: 0.27
        case .orbit: 0.22
        case .tide: 0.31
        }
        let t = time * speed
        phase = t + 0.40 * sin(t * 0.91) + 0.11 * sin(t * 2.13)
        wake = 0.63 * t + 0.27 * sin(t * 1.29 - 0.8)
        beat = StageCurve.ease(pulse, power: 2.45)
    }

    func orbitAngle(ring: Int) -> Double {
        let n = Double(ring)
        let direction = ring.isMultiple(of: 2) ? 1.0 : -1.0
        return n * 3.8 + direction * (phase * (0.45 + 0.079 * n) + 0.16 * sin(wake + n))
    }
}

struct StageField: View {
    let style: StageStyle
    var time = 3.0
    var energy = 0.0
    var pulse = 0.0
    var bands: [Float] = []
    var palette: StagePalette

    init(style: StageStyle, theme: ArtworkTheme? = nil) {
        self.init(style: style, time: 3, energy: 0, pulse: 0, bands: [],
                  palette: StagePalette(style: style, theme: theme))
    }
    init(style: StageStyle, time: Double, energy: Double, pulse: Double, bands: [Float], palette: StagePalette) {
        self.style = style
        self.time = time
        self.energy = energy
        self.pulse = pulse
        self.bands = bands
        self.palette = palette
    }

    // Interpolate across the full spectrum once per sample position. The
    // curve should be tangent-continuous even at a sharp bass/treble boundary.
    static func sample(_ bands: [Float], at x: Double) -> Double {
        guard !bands.isEmpty else { return 0 }
        let position = min(1, max(0, x)) * Double(bands.count - 1)
        let i = Int(position), t = position - Double(i)
        let a = Double(bands[i]), b = Double(bands[min(i + 1, bands.count - 1)])
        return a + (b - a) * t * t * (3 - 2 * t)
    }

    @Environment(\.displayScale) private var displayScale

    // A single stationary texture breaks up visible steps in dark gradients.
    // Keep it at physical pixel size and independent of the music clock.
    private static let grain: Image? = {
        let side = 128
        var seed: UInt32 = 0x2175
        var pixels = [UInt8]()
        pixels.reserveCapacity(side * side)
        for _ in 0..<(side * side) {
            seed = seed &* 1664525 &+ 1013904223
            pixels.append(UInt8(seed >> 24))
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: [], provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return Image(decorative: image, scale: 1).interpolation(.none)
    }()

    var body: some View {
        let palette = [palette.base, palette.first, palette.second, palette.filament]
        let accent = palette[2]
        let pixel = 1 / max(1, displayScale)
        Canvas(opaque: true) { ctx, size in
            let w = size.width, h = size.height
            guard w > 0, h > 0 else { return }
            let rect = Path(CGRect(origin: .zero, size: size))
            ctx.fill(rect, with: .color(palette[0]))
            let flow = StageFlow(time: time, pulse: pulse, style: style)
            let phase = flow.phase, wake = flow.wake, beat = flow.beat
            func cloud(_ x: Double, _ y: Double, _ radius: Double, _ color: Color, _ opacity: Double) {
                let center = CGPoint(x: x * w, y: y * h)
                let r = max(w, h) * radius
                let bounds = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
                    .intersection(CGRect(origin: .zero, size: size))
                guard !bounds.isEmpty else { return }
                let stops = Gradient(colors: [1.0, 0.89, 0.64, 0.36, 0.11, 0.0].map { color.opacity(opacity * $0) })
                ctx.fill(Path(bounds), with: .radialGradient(stops, center: center, startRadius: 0, endRadius: r))
            }
            cloud(0.23 + sin(wake) * 0.22, 0.28 + cos(phase) * 0.22,
                  0.62 + 0.09 * energy + 0.13 * beat, palette[1], 0.78)
            cloud(0.78 + cos(phase * 0.6) * 0.23, 0.91 + sin(phase) * 0.17,
                  0.52 + 0.16 * beat, palette[2], 0.50 + 0.14 * energy)
            cloud(0.51 + cos(phase) * 0.39, 0.035 + 0.07 * sin(wake), 0.47, accent, 0.32 + 0.16 * beat)

            ctx.blendMode = .plusLighter
            if style == .orbit {
                let origin = CGPoint(x: w * 0.30, y: h * 0.50)
                let base = min(w * 0.22, h * 0.39)
                cloud(0.30, 0.50, 0.39 + 0.05 * beat, palette[1], 0.46)
                cloud(0.30 + 0.19 * cos(wake), 0.50 + 0.30 * sin(wake), 0.19, palette[3], 0.16 + 0.08 * beat)
                cloud(0.17, 0.72, 0.24, palette[2], 0.16 + pulse * 0.14)
                for i in 0..<9 {
                    let n = Double(i)
                    let r = base * (0.73 + n * 0.093 + 0.021 * sin(wake + n) + beat * (0.035 + 0.003 * n))
                    let theta = flow.orbitAngle(ring: i)
                    let clockwise = !i.isMultiple(of: 2)
                    let tail = (clockwise ? -1.0 : 1) * (2.46 + 0.58 * sin(wake + n))
                    var arc = Path()
                    arc.addArc(center: origin, radius: r, startAngle: .radians(theta - tail),
                               endAngle: .radians(theta), clockwise: clockwise)
                    let tip = CGPoint(x: origin.x + cos(theta) * r, y: origin.y + sin(theta) * r)
                    let glint = Gradient(stops: [
                        .init(color: palette[3].opacity(0.94), location: 0),
                        .init(color: palette[2].opacity(0.48), location: 0.20),
                        .init(color: .clear, location: 1)
                    ])
                    let trail = GraphicsContext.Shading.radialGradient(glint, center: tip, startRadius: 0,
                                                                     endRadius: 2 * r * sin(abs(tail) / 2))
                    if i % 3 == 1 {
                        ctx.opacity = 0.085
                        ctx.stroke(arc, with: trail, lineWidth: 8)
                        ctx.opacity = 1
                    }
                    ctx.stroke(arc, with: trail, lineWidth: i % 3 == 1 ? 1.5 : 0.85)
                    let radius = 1.2 + (i % 3 == 1 ? 1.8 : 0) + pulse
                    let halo = radius * (6 + 3 * pulse)
                    ctx.fill(Path(ellipseIn: CGRect(x: tip.x - halo, y: tip.y - halo, width: halo * 2, height: halo * 2)),
                             with: .radialGradient(Gradient(colors: [palette[2].opacity(0.58), .clear]), center: tip, startRadius: 0, endRadius: halo))
                    ctx.fill(Path(ellipseIn: CGRect(x: tip.x - radius, y: tip.y - radius,
                        width: radius * 2, height: radius * 2)), with: .color(palette[3].opacity(0.86)))
                }
            } else {
                let wave = style == .tide
                let count = wave ? 21 : 15
                let sweep = 0.5 + 0.43 * sin(phase * 1.18 + 0.41 * sin(wake))
                cloud(sweep, wave ? 0.89 : 0.96 - sweep * 0.76, 0.26 + 0.09 * beat, palette[1], 0.22)
                cloud(1 - sweep, wave ? 1.03 : 0.28 + sweep * 0.66, 0.24, palette[2], 0.14 + 0.08 * beat)
                let ink = Gradient(colors: [palette[3], palette[2], palette[1], palette[3]])
                // All strands share the same horizontal bend and spectral samples.
                let samples = (0...96).map { j in
                    let x = Double(j) / 96
                    let bend = sin(4.6 * x + wake + 0.83 * sin(phase - 1.6 * x))
                    let lift = max(0, 1 - abs(x - sweep) * 2.3)
                    let depth = 0.061 + 0.027 * energy + 0.024 * Self.sample(bands, at: x) + 0.045 * beat * (0.5 + lift)
                    return (x, bend, lift, depth)
                }
                let shading = GraphicsContext.Shading.linearGradient(ink, startPoint: .zero, endPoint: CGPoint(x: w, y: h))
                var fine = Path(), highlights = Path()
                for i in 0..<count {
                    let f = Double(i) / Double(count - 1)
                    let strand = 0.5 - 0.5 * cos(.pi * f)
                    var path = Path()
                    var previous: CGPoint?
                    for (x, bend, lift, depth) in samples {
                        let first = sin(6.3 * x + phase + 1.45 * strand + 0.57 * bend)
                        let second = cos(4.8 * x - 1.6 * wake + strand * 2.8)
                        let ripple = sin(15 * x - phase * 2.3 + strand * 2.6 + bend)
                        let y: Double
                        if wave {
                            y = 0.79 + 0.13 * strand + first * depth + ripple * (0.025 + 0.013 * strand)
                                + second * 0.042 - 0.034 * beat * lift
                        } else {
                            y = 0.82 - x * 0.68 + 0.27 * strand + first * depth + second * 0.135
                                + 0.038 * bend + 0.025 * ripple * strand
                        }
                        let point = CGPoint(x: x * w, y: y * h)
                        if let previous {
                            path.addQuadCurve(to: CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2), control: previous)
                        } else { path.move(to: point) }
                        previous = point
                    }
                    if let previous { path.addLine(to: previous) }
                    let bold = i == 1 || i == count - 3
                    if bold {
                        highlights.addPath(path)
                        let center = CGPoint(x: w * (i == 1 ? sweep : 1 - sweep), y: h * 0.5)
                        let flare = Gradient(colors: [.clear, palette[3].opacity(0.27), palette[3], palette[3].opacity(0.27), .clear])
                        ctx.opacity = 0.68
                        ctx.stroke(path, with: .linearGradient(flare, startPoint: CGPoint(x: center.x - w * 0.22, y: center.y),
                                   endPoint: CGPoint(x: center.x + w * 0.22, y: center.y)),
                                   lineWidth: 1.8)
                    } else {
                        fine.addPath(path)
                    }
                }
                // Batch equal-width strokes. Keep the broad glow subtle so its
                // outer edge does not look like a second moving contour.
                ctx.opacity = (wave ? 0.19 : 0.13) + beat * 0.04
                ctx.stroke(fine, with: shading, lineWidth: 0.8)
                for (width, strength) in [(24.0, 0.014), (10.0, 0.034), (4.0, 0.075), (1.55, 0.46)] {
                    ctx.opacity = strength * (1 + 0.37 * beat)
                    ctx.stroke(highlights, with: shading, lineWidth: width)
                }
            }
            for i in 1...90 {
                let n = Double(i)
                let x = (n * 0.618034).truncatingRemainder(dividingBy: 1) + 0.024 * sin(wake + n)
                let y = (n * n * 0.1347).truncatingRemainder(dividingBy: 1) + 0.033 * cos(phase + n)
                let r = 0.65 + Double(i % 5) * 0.51 + beat * 0.50
                ctx.opacity = 0.26 + 0.22 * sin(phase * 1.8 + n)
                ctx.fill(Path(ellipseIn: CGRect(x: x * w, y: y * h, width: r, height: r)), with: .color(.white))
            }
            ctx.opacity = 1
            ctx.blendMode = .normal
            cloud(style == .orbit ? 0.70 : 0.5, 0.50, 0.48, .black, 0.63)
            if let grain = Self.grain, w >= 480 {
                ctx.opacity = 0.012
                ctx.fill(rect, with: .tiledImage(grain, scale: pixel))
            }
        }
    }
}
