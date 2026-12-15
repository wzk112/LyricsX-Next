import AppKit
import Testing
import LyricsXCore
@testable import LyricsXApp

@MainActor struct StageDynamicsTests {
    @Test func onlyHoldsGetStageEmphasisAndTheirTimingStaysIntact() {
        let options = LyricEmphasisOptions(stage: true)
        let fast = WordCue(text: "快", start: 1, end: 1.24)
        let held = WordCue(text: "光芒", start: 1, end: 3)
        let durations = [fast, held, WordCue(text: "追", start: 0, end: 0.35),
                         WordCue(text: "…", start: 4, end: 8)]
        let typical = LyricEmphasisFrame.typicalDuration(durations)
        #expect(typical == 0.35)
        for t in [0.8, 1.0, 1.1, 1.16, 1.24, 2.0] {
            let f = LyricEmphasisFrame(cue: fast, time: t, options: options)
            #expect(f.progress == fast.progress(at: t))
            #expect(f.scale == 1 && f.glow == 0 && f.lift == 0)
        }
        let high = LyricEmphasisFrame(cue: held, time: 2.12, options: options, typicalDuration: typical)
        let delayed = LyricEmphasisFrame(cue: held, time: 2.12, options: options, characterPhase: 0.7)
        let uniform = LyricEmphasisFrame(cue: held, time: 2.12, options: options, typicalDuration: 2)
        #expect(high.scale > 1 && high.scale <= 1.024 && high.glow > 0.6)
        #expect(uniform.glow < high.glow / 3)
        #expect(delayed.glow < high.glow && delayed.progress == high.progress)
        let reduced = LyricEmphasisFrame(cue: held, time: 2.12, options: .init(reduced: true, stage: true))
        #expect(reduced.scale == 1 && reduced.glow == 0 && reduced.progress == high.progress)
        for t in [0.98, 1, 3, 3.02] {
            let f = LyricEmphasisFrame(cue: held, time: t, options: options)
            #expect(f.scale == 1 && f.glow == 0 && f.lift == 0)
        }
    }

    @Test func incrementalRowsFollowTheOverlayWithoutMergingSeparateLyrics() throws {
        let text = ["我", "我们", "我们一起", "我们一起", "再见", "再见啦", "…", "走"]
        let stamps = [0.0, 0.08, 0.19, 0.29, 0.39, 3, 5, 8]
        let lines = text.indices.map { LyricLine(id: $0, time: stamps[$0], text: text[$0]) }
        let rows = MainLyricRows(lines: lines, transform: { $0 })
        #expect(rows.rowForCue == [0, 0, 0, 1, 2, 3, 4, 5])
        #expect(rows.range(of: 0) == 0...2)
        #expect(rows.starts.first?.time == 0)
        #expect(rows.row(at: nil) == nil && rows.row(at: 99) == nil)
        for index in 0...2 {
            let plan = try #require(LyricLinePresentation.incremental(lines: lines, index: index, transform: { $0 }))
            #expect(text[index] + plan.layoutTail == text[2])
            #expect(plan.stablePrefixCount == text[max(0, index - 1)].count)
        }
        #expect(LyricLinePresentation.incremental(lines: lines, index: 3, transform: { $0 }) == nil)
        #expect(StageHandoff.isRapid(lines: lines, index: 3))
        #expect(StageHandoff.duration(lines: lines, from: 2, to: 3, reduced: false) == nil)
        #expect(!StageHandoff.isRapid(lines: lines, index: 7))
        #expect(AppModel.isLyricGap(" •·… 。") && !AppModel.isLyricGap("走…"))
    }

    @Test func subtitlesKeepDistinctReadingsAndTranslationsOnly() {
        let demo = GuideDemoSession(reduced: false)
        defer { demo.stop() }
        let p = demo.model.preferences
        p.showTranslation = true
        p.showRomanization = true
        let line = LyricLine(id: 0, time: 0, text: "花", translation: "hana", attachments: ["roma": "hana"])
        #expect(p.lyricSubtitles(line).translation == nil)
        #expect(p.overlaySubtitle(line) == "hana")
        p.showRomanization = false
        #expect(p.lyricSubtitles(line).translation == "hana")
        let repeated = LyricLine(id: 2, time: 2, text: "MMMM\nMMMM", translation: "MMMM\nMMMM")
        #expect(p.overlaySubtitle(repeated) == nil && p.lyricSubtitles(repeated).translation == nil)
        #expect(p.lyricSubtitles(.init(id: 1, time: 1, text: "Echo", translation: "Echo")).translation == nil)
    }

    @Test func fastSyllablesShortenTheMoveEvenWhenLinesAreFarApart() {
        for interval in [0.073, 0.123] {
            let words = (0..<7).map { i in
                let start = 2 + Double(i) * interval
                return WordCue(text: "拍", start: start, end: start + interval)
            }
            let lines = [LyricLine(id: 0, time: 0, text: "开头"),
                         LyricLine(id: 1, time: 2, text: String(repeating: "拍", count: 7), words: words),
                         LyricLine(id: 2, time: 3.76, text: "结尾")]
            #expect(StageHandoff.isRapid(lines: lines, index: 1))
            #expect(StageHandoff.duration(lines: lines, from: 0, to: 1, reduced: false) == 0.14)
            #expect(LyricMotion.followResponse(lines: lines, index: 1) == 0.21)
            #expect(LyricLinePresentation.make(lines: lines, index: 1)?.duration == 0.21)
            #expect(!LyricMotion.hasFastOpening(.init(id: 1, time: 2, text: "拍拍拍拍",
                                                      words: Array(repeating: words[0], count: 4))))
        }
    }

    @Test func singleBandKicksReleaseBetweenBeatsAndSilenceStaysStill() {
        let meter = RhythmMeter()
        var bands = [Float](repeating: 0, count: WaveformSpectrumAnalyzer.bandCount)
        bands[2] = 0.015
        meter.consume(bands, now: 0)
        #expect(meter.pulse == 0)
        bands[2] = 0.22
        meter.consume(bands, now: 0.033)
        #expect(meter.pulse > 0.85)
        for tick in 2...17 { meter.consume(bands, now: Double(tick) / 30) }
        #expect(meter.pulse < 0.05)
        bands[2] = 0
        for tick in 18...25 { meter.consume(bands, now: Double(tick) / 30) }
        bands[2] = 0.22
        meter.consume(bands, now: 0.87)
        #expect(meter.pulse > 0.85)
    }

    @Test func fftThroughZeroSizeReaderMovesTheWindowLightAndStops() {
        final class Capture: WaveformCaptureSession {
            var sample = [Float](repeating: 0, count: WaveformSpectrumAnalyzer.bandCount)
            func start() {}
            func stop() {}
            func snapshot() -> (WaveformCaptureWorker.State, [Float]) { (.live, sample) }
        }
        let view = OverlayWaveformView(frame: .zero), capture = Capture()
        let meter = RhythmMeter(), motion = BackgroundMotion()
        view.meter = meter
        view.useCaptureFactoryForTest { _ in capture }
        view.configure(enabled: true, visible: true, playing: true, reducedMotion: false,
            bundleID: "com.apple.Music", style: .monochrome, lightGlass: false,
            theme: nil, frameRateLimit: 30, trackRevision: 1)
        let start = ProcessInfo.processInfo.systemUptime
        view.tickForTest(at: start)
        motion.advance(now: start, meter: meter)
        let signal = (0..<WaveformSpectrumAnalyzer.sampleCount).map { Float(0.1 * sin(2 * .pi * 80 * Double($0) / 48000)) }
        capture.sample = WaveformSpectrumAnalyzer().bands(left: signal, right: signal, sampleRate: 48000)
        for tick in 1...3 {
            let now = start + Double(tick) / 30
            view.tickForTest(at: now)
            motion.advance(now: now, meter: meter)
        }
        let quiet = WindowLightPose(energy: 0, pulse: 0)
        let beat = WindowLightPose(energy: motion.energy, pulse: motion.pulse)
        #expect(beat.radius - quiet.radius > 0.14)
        #expect(beat.drift > 0.05 && beat.rim - quiet.rim > 0.25)
        view.stop()
        #expect(meter.energy == 0 && meter.pulse == 0)
    }
}
