import AppKit
import SwiftUI
import Testing
import LyricsXCore
@testable import LyricsXApp

@MainActor struct StageCurveTests {
    @Test func scaleTravelAndSubtitleFollowDifferentClocks() {
        for style in StageStyle.allCases {
            func pose(_ role: Int, _ t: Double) -> StagePose {
                StagePose.sample(role: role, progress: t, style: style, compact: false, timed: true, reduced: false)
            }
            let preview = pose(1, 1), start = pose(0, 0), end = pose(0, 1)
            #expect(preview.scale == start.scale && preview.opacity == start.opacity)
            #expect(end.scale == 1 && end.opacity == 1 && end.blur == 0)
            #expect(end.reading == 1 && end.translation == 1)
            #expect(pose(0, 0.25).reading > pose(0, 0.25).translation)
            #expect(pose(0, 0.50).scale > (preview.scale + 1) / 2)
            #expect(pose(-1, 0.35).translation < pose(0, 0.35).scale)
            for i in 1...60 {
                let t = Double(i) / 60, prev = Double(i - 1) / 60
                #expect(pose(0, t).scale >= pose(0, prev).scale)
                #expect(pose(-1, t).scale <= pose(-1, prev).scale)
                #expect(pose(0, t).opacity >= pose(0, prev).opacity)
                let quick = StagePose.sample(role: 0, progress: t, style: style, compact: true, timed: true, reduced: false)
                #expect(quick.blur == 0 && quick.scale == 1 && quick.offset <= 7)
            }
        }
    }

    @Test func phaseNeverReversesAndBeatHasNoHardCut() {
        for style in StageStyle.allCases {
            var previous = StageFlow(time: 0, pulse: 0, style: style)
            var valid = true
            for i in 1...3600 {
                let frame = StageFlow(time: Double(i) / 30, pulse: Double(i % 31) / 30, style: style)
                valid = valid && frame.phase > previous.phase && frame.phase - previous.phase < 0.02
                    && frame.wake > previous.wake && frame.beat >= 0 && frame.beat <= 1
                    && frame.orbitAngle(ring: 0) > previous.orbitAngle(ring: 0)
                    && frame.orbitAngle(ring: 1) < previous.orbitAngle(ring: 1)
                previous = frame
            }
            #expect(valid)
        }
        #expect(StageCurve.ease(0.001, power: 3.45) < 0.00001)
        #expect(StageCurve.ease(0.999, power: 3.45) > 0.99999)
    }

    @Test func longNoteLiftsBeforeItGlows() {
        let cue = WordCue(text: "风", start: 0, end: 2)
        func frame(_ t: Double) -> LyricEmphasisFrame {
            LyricEmphasisFrame(cue: cue, time: t, options: .init(stage: true))
        }
        #expect(frame(0.2).lift > 0 && frame(0.2).glow == 0)
        #expect(frame(0.85).lift > frame(1.3).lift && frame(0.85).glow < frame(1.3).glow)
        #expect(frame(2).glow == 0 && frame(2).lift == 0 && frame(2).scale == 1)
    }
}

extension StageCurveTests {
    /// Fixed-time samples of the production field, rail, cover and text.
    /// No display refresh rate or player permissions are assumed.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LYRICSX_STAGE_FRAMES"] != nil))
    func recordStagePasses() async throws {
        _ = NSApplication.shared
        let demo = GuideDemoSession(reduced: false)
        let m = demo.model
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LYRICSX_STAGE_FRAMES"]))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let size = CGSize(width: 960, height: 540)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close(); demo.stop() }
        m.preferences.stageFollowsCover = false
        m.preferences.showTranslation = true
        m.preferences.reduceMotion = false
        var doc = DemoContent.document
        let cue = doc.lines[4]
        doc.lines[4].words = cue.words.enumerated().map { i, word in
            let start = cue.time + Double(i) * 0.29
            return WordCue(text: word.text, start: start, end: i == cue.words.count - 1 ? cue.time + 4.1 : start + 0.29)
        }
        m.session.accept(.init(track: DemoContent.track, position: 22, isPlaying: false), shouldSearch: false)
        m.session.use(doc, persist: false)
        m.immersive = true
        m.mainWindowVisible = true
        let host = NSHostingView(rootView: AnyView(Color.black))
        panel.contentView = host
        panel.center()
        panel.orderFrontRegardless()
        for style in StageStyle.allCases {
            m.preferences.stageStyle = style
            let split = style == .orbit
            let width = size.width * (split ? 0.46 : 0.85)
            let player = ImmersivePlayer(model: m)
            let palette = StagePalette(style: style, theme: nil)
            let duration = try #require(StageHandoff.duration(lines: doc.lines, from: 3, to: 4, reduced: false))
            let frames = style == .tide ? 144 : 102
            for i in 0..<frames {
                let t = Double(i) / 30
                let local = t - 0.9
                m.session.seek(to: cue.time + local)
                let index = try #require(m.session.currentLineIndex)
                let progress = local < 0 ? 1 : min(1, local / duration)
                let rail = StageVerseRail(lines: doc.lines, index: index, style: style, reduced: false) { j, active, pose in
                    player.verse(doc, index: j, active: active, width: width, height: size.height, pose: pose)
                }
                let view = ZStack {
                    StageField(style: style, time: t + 1.5, energy: 0, pulse: 0, bands: [], palette: palette)
                    if split {
                        player.album(side: min(size.width * 0.30, size.height * 0.48), metadata: false)
                            .position(x: size.width * 0.3, y: size.height / 2)
                    }
                    rail.scene(focus: index, progress: progress, fromRapid: false)
                        .frame(width: width, height: size.height * 0.70)
                        .position(x: size.width * (split ? 0.72 : 0.50), y: size.height / 2)
                }
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .frame(width: size.width, height: size.height)
                host.rootView = AnyView(view)
                if i == 0 { try await Task.sleep(for: .milliseconds(150)) }
                try autoreleasepool {
                    host.layoutSubtreeIfNeeded()
                    let b = try #require(NSBitmapImageRep(bitmapDataPlanes: nil,
                        pixelsWide: 1440, pixelsHigh: 810, bitsPerSample: 8, samplesPerPixel: 4,
                        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                    b.size = size
                    host.cacheDisplay(in: host.bounds, to: b)
                    let file = style.rawValue + String(format: "-%04d.jpg", i)
                    try #require(b.representation(using: .jpeg, properties: [.compressionFactor: 0.96]))
                        .write(to: url.appendingPathComponent(file))
                }
                await Task.yield()
            }
        }
    }
}
