import AppKit
import SwiftUI
import Testing
import LyricsXCore
import LyricsXServices
@testable import LyricsXApp

@MainActor struct StageTests {
    @Test func windowLightAndFullScreenPaletteAreIndependent() throws {
        let demo = GuideDemoSession(reduced: false)
        defer { demo.stop() }
        let p = demo.model.preferences
        #expect(p.musicReactive)
        #expect(MotionSurface.resolve(fullScreen: false, flow: p.flowBackground) == nil)
        #expect(MotionSurface.resolve(fullScreen: true, flow: false) == .fullScreen)
        p.flowBackground = true
        p.stageFollowsCover = true
        let saved = Preferences(defaults: try #require(UserDefaults(suiteName: demo.suite)))
        #expect(saved.flowBackground && saved.stageFollowsCover && !saved.followArtworkColors)
        #expect(MotionSurface.resolve(fullScreen: false, flow: saved.flowBackground) == .window)
        let theme = ArtworkTheme(accent: "D45361", sung: "FFFFFF", unsung: "747474", secondary: "FFFFFF", palette: ["DD5361", "F89930"])
        for style in StageStyle.allCases {
            let original = StagePalette(style: style, theme: nil)
            #expect(StagePalette(style: style, theme: .neutral) == original)
            let colored = StagePalette(style: style, theme: theme)
            #expect(colored != original)
            #expect(LyricTypography.luminance(LyricTypography.hex(colored.base)) < 0.04)
        }
    }

    @Test func beatsHaveAttackDecayAndContinuousBandBoundaries() {
        let meter = RhythmMeter(), motion = BackgroundMotion()
        let peak = Array(repeating: Float(0.8), count: WaveformSpectrumAnalyzer.bandCount)
        motion.advance(now: 0, meter: meter)
        meter.consume(peak, now: 0)
        motion.advance(now: 1.0/60, meter: meter)
        #expect(meter.pulse > 0.7 && motion.pulse > 0 && motion.pulse < 0.18)
        for i in 2...12 { motion.advance(now: Double(i)/60, meter: meter) }
        let high = motion.pulse
        #expect(high > 0.6)
        motion.advance(now: 0.22, meter: nil)
        #expect(motion.pulse < high && motion.pulse > high * 0.9)
        let t = motion.time
        motion.pause()
        motion.advance(now: 120, meter: nil)
        #expect(motion.time == t)
        #expect(StageField.sample([], at: 0.4) == 0)
        #expect(StageField.sample([0, 1], at: 0.5) == 0.5)
        #expect(abs(StageField.sample([0, 1, 0], at: 0.4999) - 1) < 0.0001)
    }

    @Test func adjacentVersesMoveButSeeksAndReducedMotionSnap() {
        let lines = [0.0, 2, 2.3, 8].enumerated().map { LyricLine(id: $0.offset, time: $0.element, text: "一行") }
        #expect(StageHandoff.duration(lines: lines, from: 0, to: 2, reduced: false) == nil)
        #expect(StageHandoff.duration(lines: lines, from: 1, to: 2, reduced: true) == nil)
        #expect(StageHandoff.duration(lines: lines, from: 1, to: 0, reduced: false) == nil)
        #expect((StageHandoff.duration(lines: lines, from: 0, to: 1, reduced: false) ?? 1) < 0.2)
        #expect(StageHandoff.duration(lines: lines, from: 1, to: 2, reduced: false) == 0.14)
        #expect(StageHandoff.duration(lines: lines, from: 2, to: 3, reduced: false) == 0.54)
    }

    @Test func versionFiltersDistinguishSourceReadingsFromGeneratedText() {
        let plain = LyricsDocument(lines: [.init(id: 0, time: 2, text: "君の声")])
        #expect(!VersionFilter.readings.includes(plain))
        let timed = LyricsDocument(lines: [.init(id: 0, time: 2, text: "君の声", translation: "你的声音",
            words: [.init(text: "君の声", start: 2, end: 5)], attachments: ["roma": "kimi no koe"])])
        #expect(VersionFilter.allCases.allSatisfy { $0.includes(timed) })
        #expect(!VersionFilter.translated.includes(plain) && !VersionFilter.word.includes(plain))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LYRICSX_STAGE_QA"] == "1"))
    func renderSearchComparison() async throws {
        _ = NSApplication.shared
        let demo = GuideDemoSession(reduced: true)
        let m = demo.model
        let dir = URL(fileURLWithPath: "/tmp/lyricsx-stage-qa")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        m.session.accept(.init(track: DemoContent.track, position: 12, isPlaying: false), shouldSearch: false)
        m.session.use(DemoContent.document, persist: false)
        let single = LyricsDocument(title: "慢慢亮起来", artist: "LyricsX Studio", source: "LRCLIB",
            lines: DemoContent.document.lines.map { .init(id: $0.id, time: $0.time, text: $0.text) })
        let other = LyricsDocument(title: "慢慢亮起来 · Nightfall (Live Session)", artist: "LyricsX Studio",
            source: "本地", plainText: "把今天的喧嚣轻轻放下")
        let results = [DemoContent.document, single, other].enumerated().map { LyricCandidate(document: $0.element, score: 100 - Double($0.offset)) }
        let search = LyricsSearchController(model: m, read: { _, _, _, update in
            AsyncThrowingStream { continuation in
                for result in results {
                    update(.init(source: result.document.source, count: 1, isSearching: false, issue: nil))
                    continuation.yield(result)
                }
                continuation.finish()
            }
        })
        let win = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close(); search.cancel(); demo.stop() }
        let host = NSHostingView(rootView: SearchView(model: m, controller: search).background(Color(nsColor: .windowBackgroundColor)))
        win.contentView = host
        win.center(); win.orderFrontRegardless()
        for _ in 0..<50 where search.results.count < 3 { try await Task.sleep(for: .milliseconds(50)) }
        try #require(search.results.count == 3)
        search.preview(results[1])
        #expect(search.canApplyPreview && m.session.document?.id == DemoContent.document.id)
        for light in [false, true] {
            win.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            try await Task.sleep(for: .milliseconds(480))
            host.layoutSubtreeIfNeeded()
            let b = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: b)
            try #require(b.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(light ? "search-light.png" : "search.png"))
        }
        search.clearPreview()
        #expect(!search.canApplyPreview && m.session.document?.id == DemoContent.document.id)
    }

    @Test func breaksRespectOffsetsLongSustainsAndMissingEndTimes() throws {
        let demo = GuideDemoSession(reduced: true)
        defer { demo.stop() }
        let s = demo.model.session
        s.accept(.init(track: .init(playerID: "lyricsx.demo", playerName: "Test", title: "Break", duration: 80),
                       position: 0, isPlaying: false), shouldSearch: false)
        s.use(.init(lines: [
            .init(id: 0, time: 8, text: "音", words: [.init(text: "音", start: 8, end: 20)]),
            .init(id: 1, time: 22, text: "声", words: [.init(text: "声", start: 22, end: 24)]),
            .init(id: 2, time: 36, text: "第三句"),
            .init(id: 3, time: 52, text: "末句")
        ]), persist: false)
        #expect(s.countdown?.kind == .intro && s.countdown?.seconds == 8)
        #expect(s.countdown?.label == "前奏  ·  8 秒")
        s.seek(to: 15)
        #expect(s.countdown == nil)
        s.seek(to: 24.2)
        #expect(s.countdown?.kind == .interlude && s.countdown?.seconds == 12)
        s.setGlobalOffset(1000)
        #expect(s.countdown?.seconds == 11)
        s.seek(to: 35)
        #expect(s.countdown == nil)
        s.seek(to: 46.5)
        #expect(s.countdown == nil)
        s.seek(to: 47)
        #expect(s.countdown?.kind == .next && s.countdown?.seconds == 4)
        s.seek(to: 60)
        #expect(s.countdown == nil)
        s.use(try LyricsCodec.parse("[00:01]第一句\n[00:07]…\n[00:15]第二句"), persist: false)
        s.seek(to: 7)
        #expect(s.countdown?.kind == .interlude && s.countdown?.nextIndex == 2)
        s.suppressLyrics()
        #expect(s.countdown == nil)
    }

    @Test func readingsPreferSourceAndSurviveRoundTrip() throws {
        let lrc = "[00:01.00]君の声\n[00:01.00][fu]<きみ,0,1><こえ,2,3>\n[00:05.00]明日"
        let doc = try LyricsCodec.parse(lrc)
        let reading = try #require(LyricReadings.reading(doc.lines[0]))
        #expect(reading.contains("kimi") && reading.contains("koe"))
        #expect(LyricReadings.reading(.init(id: 0, time: 0, text: "君の名前"))?.contains("namae") == true)
        #expect(LyricReadings.reading(.init(id: 0, time: 0, text: "星の光をたどって"))?.contains("tadotte") == true)
        #expect(LyricReadings.reading(.init(id: 0, time: 0, text: "原文")) == nil)
        #expect(LyricReadings.reading(.init(id: 0, time: 0, text: "花", attachments: ["ro":"<hana,0,1>"])) == "hana")
        #expect(LyricReadings.reading(.init(id: 0, time: 0, text: "花", attachments: ["ro":"<bad,0,88>"])) == nil)
        let plain = try LyricsCodec.parse("[00:01]原文\n[00:01][roma]yuan wen\n[00:02]第二行")
        #expect(LyricReadings.reading(try LyricsCodec.parse(LyricsCodec.export(plain)).lines[0]) == "yuan wen")
        let ttml = """
        <tt><body><div><p begin="1s" end="5s">花<span role="x-roman">hana</span></p><p begin="13s">空</p></div></body></tt>
        """
        let restored = try LyricsCodec.parse(LyricsCodec.export(LyricsCodec.parse(ttml)))
        #expect(LyricReadings.reading(restored.lines[0]) == "hana")
        #expect(restored.lines[0].attachments["ttml-end-seconds"] == "5.0")
    }
    @Test func oneAudioTapForTwoSurfacesAndBoundedBeatResponse() {
        final class Mock: WaveformCaptureSession {
            var starts = 0, stops = 0
            func start() { starts += 1 }
            func stop() { stops += 1 }
            func snapshot() -> (WaveformCaptureWorker.State, [Float]) { (.live, []) }
        }
        let mock = Mock()
        let a = PlayerSpectrumLease("fixture") { _ in mock }, b = PlayerSpectrumLease("fixture") { _ in mock }
        a.start(); b.start(); b.start()
        #expect(mock.starts == 1)
        b.stop()
        #expect(mock.stops == 0)
        a.stop()
        #expect(mock.stops == 1)
        let meter = RhythmMeter()
        meter.consume(Array(repeating: 0, count: 24), now: 1)
        #expect(meter.pulse == 0)
        meter.consume(Array(repeating: 0.6, count: 24), now: 1.05)
        #expect(meter.pulse > 0.7 && meter.energy > 0)
        for n in 1...60 { meter.consume(Array(repeating: 0.6, count: 24), now: 1.05 + Double(n)/30) }
        #expect(meter.pulse < 0.01)
        meter.reset()
        #expect(meter.energy == 0 && meter.bands.max() == 0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LYRICSX_FULLSCREEN_QA"] == "1"))
    func fullScreenHidesAndRestoresTheExistingOverlay() async throws {
        _ = NSApplication.shared
        let demo = GuideDemoSession(reduced: true)
        let m = demo.model
        let owner = MainWindowController(model: m, frameAutosaveName: nil)
        let overlay = OverlayController(model: m, frameAutosaveName: nil)
        defer { owner.stop(); overlay.stop(); demo.stop() }
        m.preferences.overlayVisible = true
        owner.show()
        let window = try #require(owner.window)
        try await Task.sleep(for: .milliseconds(550))
        #expect(overlay.panel.isVisible)
        m.toggleStage?()
        for _ in 0..<60 where !m.immersive { try await Task.sleep(for: .milliseconds(100)) }
        try #require(window.styleMask.contains(.fullScreen) && m.immersive)
        try await Task.sleep(for: .milliseconds(550))
        #expect(!overlay.panel.isVisible && m.preferences.overlayVisible)
        m.toggleStage?()
        for _ in 0..<60 where m.immersive { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(550))
        #expect(!window.styleMask.contains(.fullScreen) && !m.immersive)
        #expect(overlay.panel.isVisible && m.preferences.overlayVisible)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LYRICSX_STAGE_QA"] == "1"))
    func renderNativeStages() async throws {
        _ = NSApplication.shared
        let demo = GuideDemoSession(reduced: false)
        let m = demo.model, p = m.preferences
        let dir = URL(fileURLWithPath: "/tmp/lyricsx-stage-qa")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let win = NSPanel(contentRect: NSRect(x: 0,y: 0,width: 1120,height: 690),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        defer { win.close(); demo.stop() }
        m.session.accept(.init(track: DemoContent.track, position: 0, isPlaying: false), shouldSearch: false)
        m.session.use(DemoContent.document, persist: false)
        m.session.seek(to: DemoContent.document.lines[3].time + 1.3)
        let host = NSHostingView(rootView: MainView(model: m))
        win.contentView = host
        win.center(); win.orderFrontRegardless()
        m.mainWindowVisible = true
        func snap(_ name: String, delay: Int = 950) async throws {
            m.updateMainLyricSelection()
            try await Task.sleep(for: .milliseconds(delay))
            host.layoutSubtreeIfNeeded()
            let b = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: b)
            try #require(b.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name + ".png"))
        }
        try await snap("player")
        p.flowBackground = true
        try await snap("window-flow")
        // Demo playback never opens a real audio tap. Drive the production
        // light with the same FFT as the player to compare its range.
        let signal = (0..<WaveformSpectrumAnalyzer.sampleCount).map { Float(0.14 * sin(2 * .pi * 80 * Double($0) / 48000)) }
        let bass = WaveformSpectrumAnalyzer().bands(left: signal, right: signal, sampleRate: 48000)
        let position = DemoContent.document.lines[3].time + 1.3
        m.session.accept(.init(track: DemoContent.track, position: position, isPlaying: true), shouldSearch: false)
        m.session.use(DemoContent.document, persist: false)
        m.session.seek(to: position)
        #expect(m.overlayPresentationMode == .lyrics)
        m.mainWindowVisible = true
        try await snap("light-quiet")
        let start = ProcessInfo.processInfo.systemUptime
        for i in 0...3 {
            m.rhythmMeter.consume(bass, now: start + Double(i) / 30)
            try await Task.sleep(for: .milliseconds(33))
        }
        try await snap("light-beat", delay: 10)
        m.rhythmMeter.reset()
        try await snap("light-release", delay: 700)
        m.session.accept(.init(track: DemoContent.track, position: position, isPlaying: false), shouldSearch: false)
        m.session.use(DemoContent.document, persist: false)
        m.session.seek(to: position)
        #expect(m.overlayPresentationMode == .lyrics)
        m.immersive = true
        for style in StageStyle.allCases {
            p.stageStyle = style
            m.session.seek(to: DemoContent.document.lines[3].time + 1.3)
            try await snap(style.rawValue)
            m.session.seek(to: DemoContent.document.lines[4].time + 0.1)
            try await snap(style.rawValue + "-moving", delay: 95)
            try await snap(style.rawValue + "-settled", delay: 550)
        }
        p.stageFollowsCover = true
        for style in StageStyle.allCases {
            p.stageStyle = style
            try await snap(style.rawValue + "-cover")
        }
        p.stageFollowsCover = false
        m.session.accept(.init(track: DemoContent.track, position: 0, isPlaying: true), shouldSearch: false)
        m.session.use(DemoContent.document, persist: false)
        m.session.seek(to: DemoContent.document.lines[3].time + 0.75)
        m.mainWindowVisible = true
        try await Task.sleep(for: .seconds(3.5))
        try await snap("listening")
        m.session.accept(.init(track: DemoContent.track, position: 0, isPlaying: false), shouldSearch: false)
        p.showRomanization = true
        let raw = "[00:10]星の光をたどって\n[00:10][tr]沿着星光前行\n[00:15]遠い空まで"
        m.session.use(try LyricsCodec.parse(raw), persist: false)
        m.session.seek(to: 0)
        try await snap("intro")
        m.session.seek(to: 11)
        #expect(m.session.currentLineIndex == 0 && m.overlayPresentationMode == .lyrics)
        try await snap("roma")
        p.stageStyle = .orbit
        m.session.use(.init(lines: [.init(id: 0, time: 0, text: "風の中で静かに光る星を見上げて、君と歩いたあの道をもう一度思い出す", translation: "在风中仰望悄然闪耀的星辰，又想起了与你走过的那条路"),
                                     .init(id: 1, time: 14, text: "次の駅へ")]), persist: false)
        m.session.seek(to: 1)
        try await snap("long")
        p.showRomanization = false
        let phrases = ["晚风吹过", "一起", "一起向", "一起向前走", "别停下", "再出发", "穿过那束光"]
        let stamps = [0.0, 2, 2.12, 2.25, 2.45, 2.69, 4]
        let burst = LyricsDocument(lines: phrases.indices.map {
            LyricLine(id: $0, time: stamps[$0], text: phrases[$0])
        })
        m.session.use(burst, persist: false)
        m.session.seek(to: 2.18)
        try await snap("prefix")
        m.session.seek(to: 2.38)
        try await snap("complete", delay: 180)
        m.session.seek(to: 2.55)
        try await snap("rapid", delay: 160)
        m.immersive = false
        m.session.seek(to: 2.18)
        try await snap("main-prefix")
        m.session.seek(to: 2.38)
        try await snap("main-complete", delay: 240)
        m.immersive = true
        p.stageStyle = .tide
        m.session.use(try LyricsCodec.parse("没有时间轴的歌词\n上下滚动，自由阅读"), persist: false)
        try await snap("plain")
        m.session.suppressLyrics()
        try await snap("art")
        #expect(!p.overlayWaveformEnabled && p.musicReactive)
    }
}
