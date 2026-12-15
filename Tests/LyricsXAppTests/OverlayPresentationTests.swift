import AppKit
import SwiftUI
import Testing
import LyricsXCore
@testable import LyricsXApp

private struct PendingOverlayRepository: LyricsRepository {
    func lyrics(for track: Track, forceRefresh: Bool) -> AsyncThrowingStream<LyricCandidate, Error> { .init { _ in } }
    func save(_ document: LyricsDocument, for track: Track) async throws {}
}

private struct NativeOverlaySongCardFixture: View {
    let model: AppModel
    var animated = true
    var body: some View {
        let display = OverlayDisplaySnapshot(model: model, at: ProcessInfo.processInfo.systemUptime)
        OverlaySongCardTransition(display: display,
            layout: .init(width: 620, title: display.track?.title, artist: display.track?.artist),
            lightGlass: false, animated: animated)
            .modifier(OverlayContentTransition(identity: .init(track: String(display.trackRevision)), animatesArrival: false))
            .foregroundStyle(.white).frame(width: 620, height: 120).background(.black)
    }
}

private func whiteInkBounds(_ bitmap: NSBitmapImageRep, columns: Range<Int>? = nil) throws -> CGRect {
    let image = try #require(bitmap.cgImage)
    let context = try #require(CGContext(data: nil, width: bitmap.pixelsWide, height: bitmap.pixelsHigh,
        bitsPerComponent: 8, bytesPerRow: bitmap.pixelsWide * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: .init(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
    let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    var left = bitmap.pixelsWide, right = 0, top = bitmap.pixelsHigh, bottom = 0
    for y in 0..<bitmap.pixelsHigh {
        for x in columns ?? 0..<bitmap.pixelsWide {
            // Convert extended-range output once, not one NSColor per pixel.
            if bytes[y * context.bytesPerRow + x * 4 + 1] > 127 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
    }
    return .init(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
}

@Suite @MainActor struct OverlayPresentationTests {
    private func fixture(_ run: (AppModel) throws -> Void) throws {
        let suite = "LyricsXTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(repository: PendingOverlayRepository(), preferences: Preferences(defaults: defaults))
        defer { model.stop() }
        model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "First"), position: 2, isPlaying: false), shouldSearch: false)
        model.session.use(.init(lines: [.init(id: 0, time: 0, text: "First lyric")]), persist: false)
        try run(model)
    }

    @Test func stoppedOverlayCannotBeReopenedByDelayedVisibilityUpdates() throws {
        try fixture { model in
            let controller = OverlayController(model: model, frameAutosaveName: nil)
            controller.stop()
            controller.setUserVisible(true)
            #expect(!controller.panel.isVisible && !controller.controlPanel.isVisible)
        }
    }

    @Test func cachedSongHandoverKeepsOneCoherentFrameAndSkipsLoadingCard() throws {
        try fixture { model in
            let presentation = OverlayPresentation(); defer { presentation.stop() }
            presentation.update(model: model, at: 10)
            model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Second"), position: 0, isPlaying: true))
            presentation.update(model: model, at: 10.01)
            let held = try #require(presentation.held)
            #expect(held.track?.title == "First" && held.document?.lines.first?.text == "First lyric")
            #expect(!held.compact && !held.playing && held.position == 2)
            let newDocument = LyricsDocument(lines: [.init(id: 0, time: 0, text: "Second lyric")])
            model.session.use(newDocument, persist: false)
            presentation.update(model: model, at: 10.06)
            #expect(presentation.held == nil && presentation.preparingSince == nil)
            #expect(model.session.document?.id == newDocument.id && model.session.track?.title == "Second")
            presentation.finishIfDue(model: model, at: 20)
            #expect(presentation.held == nil && model.session.document?.id == newDocument.id)
        }
    }

    @Test func rapidSkipsKeepTheOriginalShortDeadlineAndSlowSearchReleasesIt() throws {
        try fixture { model in
            let presentation = OverlayPresentation(); defer { presentation.stop() }
            presentation.update(model: model, at: 10)
            for index in 0..<3 {
                model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Skip \(index)"), position: 0, isPlaying: true))
                presentation.update(model: model, at: 10.01 + Double(index) * 0.05)
                #expect(presentation.preparingSince == 10.01)
            }
            presentation.finishIfDue(model: model, at: 10.16)
            #expect(presentation.held != nil)
            presentation.finishIfDue(model: model, at: 10.18)
            #expect(presentation.held == nil && model.session.track?.title == "Skip 2")
            presentation.update(model: model, at: 10.19)
            #expect(presentation.held == nil) // No repeated old-frame hold during a slow search.
        }
    }

    @Test func songCardsWithoutDocumentsHoldAcrossRapidSkipsAndCommitCachedResults() throws {
        try fixture { model in
            model.session.suppressLyrics()
            #expect(model.session.document == nil && model.overlayPresentationMode == .song)
            let presentation = OverlayPresentation(); defer { presentation.stop() }
            presentation.update(model: model, at: 10)
            for index in 0..<3 {
                model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Skip \(index)"), position: 0, isPlaying: true))
                presentation.update(model: model, at: 10.01 + Double(index) * 0.04)
                let held = try #require(presentation.held)
                #expect(held.track?.title == "First" && held.document == nil && held.mode == .song)
                #expect(presentation.preparingSince == 10.01)
            }
            model.session.use(.init(plainText: "Instrumental"), persist: false)
            presentation.update(model: model, at: 10.13)
            #expect(presentation.held == nil && model.overlayPresentationMode == .song)
            presentation.finishIfDue(model: model, at: 11)
            #expect(presentation.held == nil && model.session.track?.title == "Skip 2")
        }
    }

    @Test func compactSearchHandoverExpiresOnceAndReduceMotionCancelsIt() throws {
        try fixture { model in
            model.session.suppressLyrics()
            let presentation = OverlayPresentation(); defer { presentation.stop() }
            presentation.update(model: model, at: 10)
            model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Waiting"), position: 0, isPlaying: false))
            presentation.update(model: model, at: 10.01)
            #expect(presentation.held?.mode == .song)
            presentation.finishIfDue(model: model, at: 10.18)
            #expect(presentation.held == nil)
            for time in [10.19, 10.3, 10.5] {
                presentation.update(model: model, at: time)
                #expect(presentation.held == nil)
            }
            model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Latest"), position: 0, isPlaying: false))
            presentation.update(model: model, at: 10.6)
            #expect(presentation.held?.track?.title == "Waiting")
            model.preferences.reduceMotion = true
            presentation.update(model: model, at: 10.61)
            #expect(presentation.held == nil && presentation.preparingSince == nil)
        }
    }

    @Test func nativeSongCardArtworkHoldsThroughMissingMetadataAndCrossfadesToLatest() async throws {
        _ = NSApplication.shared
        let suite = "LyricsXTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(repository: PendingOverlayRepository(), preferences: Preferences(defaults: defaults))
        defer { model.stop() }
        model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Artwork"), position: 0, isPlaying: false), shouldSearch: false)
        func image(_ color: NSColor) -> NSImage {
            NSImage(size: .init(width: 64, height: 64), flipped: false) { rect in
                color.setFill(); rect.fill(); return true
            }
        }
        model.artwork = image(.red)
        let host = NSHostingView(rootView: NativeOverlaySongCardFixture(model: model))
        let window = NSWindow(contentRect: .init(x: 80, y: 100, width: 620, height: 120),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host; window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        func colorCounts() throws -> (red: Int, blue: Int, mixed: Int, green: Int, redPresent: Int, bluePresent: Int) {
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let source = try #require(bitmap.cgImage)
            let context = try #require(CGContext(data: nil, width: source.width, height: source.height,
                bitsPerComponent: 8, bytesPerRow: source.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(source, in: .init(x: 0, y: 0, width: source.width, height: source.height))
            let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            var red = 0, blue = 0, mixed = 0, green = 0, redPresent = 0, bluePresent = 0
            for pixel in 0..<(source.width * source.height) {
                let r = Int(bytes[pixel * 4]), g = Int(bytes[pixel * 4 + 1]), b = Int(bytes[pixel * 4 + 2])
                if r > 180 && g < 30 && b < 30 { red += 1 }
                if b > 180 && g < 30 && r < 30 { blue += 1 }
                if r > 35 && b > 35 && g < 30 { mixed += 1 }
                if g > 180 && r < 30 && b < 30 { green += 1 }
                if r > 35 && g < 30 && b < 30 { redPresent += 1 }
                if b > 35 && g < 30 && r < 30 { bluePresent += 1 }
            }
            return (red, blue, mixed, green, redPresent, bluePresent)
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(try colorCounts().red > 1000)
        var replacement = Track(playerID: "test", playerName: "Test", title: "Replacement")
        model.bridge.onSnapshot?(.init(track: replacement, position: 0, isPlaying: false))
        try await Task.sleep(for: .milliseconds(80))
        #expect(try colorCounts().red > 1000) // A new revision with late bytes never exposes the note.
        replacement.artworkData = try #require(NSBitmapImageRep(cgImage: try #require(image(.blue)
            .cgImage(forProposedRect: nil, context: nil, hints: nil))).representation(using: .png, properties: [:]))
        model.bridge.onSnapshot?(.init(track: replacement, position: 0, isPlaying: false))
        try await Task.sleep(for: .milliseconds(150))
        #expect(try colorCounts().mixed > 300) // Both old and new pixels exist mid-transition.
        try await Task.sleep(for: .milliseconds(450))
        let settled = try colorCounts()
        #expect(settled.blue > 1000 && settled.red == 0 && settled.mixed == 0)
        // A whole-row transition keeps both cards in their own positions:
        // moving between one and two title lines must not teleport the cover.
        for (title, color, expectsRed) in [
            (String(repeating: "A long title with featured musicians ", count: 4), NSColor.red, true),
            ("Short", NSColor.blue, false)
        ] {
            model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: title),
                position: 0, isPlaying: false), shouldSearch: false)
            model.artwork = image(color)
            try await Task.sleep(for: .milliseconds(150))
            let midway = try colorCounts()
            #expect(midway.redPresent + midway.mixed > 300 && midway.bluePresent + midway.mixed > 300, "title: \(title), counts: \(midway)")
            try await Task.sleep(for: .milliseconds(450))
            let latest = try colorCounts()
            if expectsRed { #expect(latest.red > 1000 && latest.blue == 0 && latest.mixed == 0) }
            else { #expect(latest.blue > 1000 && latest.red == 0 && latest.mixed == 0) }
        }
        model.artwork = image(.red)
        try await Task.sleep(for: .milliseconds(50))
        model.artwork = image(.green); host.rootView = NativeOverlaySongCardFixture(model: model, animated: false)
        try await Task.sleep(for: .milliseconds(60))
        let cancelled = try colorCounts()
        #expect(cancelled.green > 1000 && cancelled.red == 0 && cancelled.blue == 0 && cancelled.mixed == 0)
    }

    @Test func introEmptyLinesAndDotPlaceholdersUseWaitingDots() throws {
        try fixture { model in
            let document = LyricsDocument(lines: [.init(id: 0, time: 5, text: "A real lyric"),
                .init(id: 1, time: 10, text: ""), .init(id: 2, time: 15, text: " ••• "),
                .init(id: 3, time: 20, text: "… …"), .init(id: 4, time: 25, text: "Wait...")])
            model.session.use(document, persist: false)
            for time in [0.0, 10, 15, 20] {
                model.session.seek(to: time)
                #expect(model.overlayPresentationMode == .waiting)
            }
            for time in [5.0, 25] {
                model.session.seek(to: time)
                #expect(model.overlayPresentationMode == .lyrics)
            }
        }
    }

    @Test func waitingKeepsItsHeaderAndRendersDotsWithoutTheArtworkCard() throws {
        try fixture { model in
            model.preferences.reduceMotion = true
            model.session.use(.init(lines: [.init(id: 0, time: 20, text: "Later lyric")]), persist: false)
            model.artwork = NSImage(size: .init(width: 64, height: 64), flipped: false) { rect in
                NSColor.white.setFill(); rect.fill(); return true
            }
            for width in [320.0, 620, 1000] {
                model.preferences.overlayWidth = width
                let height = OverlayPresentationMode.waitingHeight
                @MainActor func render(countdown: Bool) throws -> NSBitmapImageRep {
                    model.preferences.showCountdown = countdown
                    let renderer = ImageRenderer(content: OverlayView(model: model, viewport: .init(width: width))
                        .frame(width: width, height: height).background(.black).environment(\.colorScheme, .dark))
                    renderer.scale = 1
                    return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                }
                let timer = try whiteInkBounds(render(countdown: true), columns: (Int(width / 2) - 60)..<(Int(width / 2) + 60))
                #expect(timer.width > 60 && timer.height > 9)
                let bitmap = try render(countdown: false)
                let ink = try whiteInkBounds(bitmap, columns: (Int(width / 2) - 20)..<(Int(width / 2) + 20))
                #expect(ink.width > 20 && ink.width < 35 && ink.height <= 6)
                #expect(abs(ink.midX - width / 2) <= 2)
                let allInk = try whiteInkBounds(bitmap)
                #expect(allInk.minX >= 24 && allInk.minX < 60 && allInk.width > width / 3)
            }
            model.session.use(.init(plainText: "Instrumental"), persist: false)
            #expect(model.overlayPresentationMode == .song)
        }
    }

    @Test func waitingLoadingAndFinishedSearchResizeAtTheSameTopWithoutReplacingTheHost() async throws {
        _ = NSApplication.shared
        let suite = "LyricsXTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        prefs.reduceMotion = true; prefs.hideWhenPaused = false
        let model = AppModel(repository: PendingOverlayRepository(), preferences: prefs)
        defer { model.stop() }
        model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Waiting"), position: 0, isPlaying: false))
        #expect(model.overlayPresentationMode == .waiting && model.session.isSearching)
        let overlay = OverlayController(model: model, frameAutosaveName: nil)
        defer { overlay.stop() }
        let top = overlay.panel.frame.maxY, width = overlay.panel.frame.width
        let host = overlay.lyricHostingView
        #expect(abs(overlay.panel.frame.height - OverlayPresentationMode.waitingHeight) < 0.5)
        model.session.use(.init(lines: [.init(id: 0, time: 0, text: "Visible lyric"),
                                       .init(id: 1, time: 5, text: ""), .init(id: 2, time: 8, text: "Next lyric")]), persist: false)
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.overlayPresentationMode == .lyrics && overlay.panel.frame.height > OverlayPresentationMode.waitingHeight)
        model.session.seek(to: 5)
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.overlayPresentationMode == .waiting && abs(overlay.panel.frame.height - OverlayPresentationMode.waitingHeight) < 0.5)
        model.session.suppressLyrics()
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.overlayPresentationMode == .song)
        #expect(abs(overlay.panel.frame.height - OverlaySongCardLayout(width: width,
            title: model.session.track?.title, artist: model.session.track?.artist).height) < 0.5)
        #expect(abs(overlay.panel.frame.maxY - top) < 0.5 && abs(overlay.panel.frame.width - width) < 0.5 && overlay.lyricHostingView === host)
    }

    @Test func hiddenMainSelectionFreezesWhilePlaybackAndOverlayContinue() throws {
        try fixture { model in
            model.session.use(.init(lines: (0..<10).map { .init(id: $0, time: Double($0), text: "Line \($0)") }), persist: false)
            model.mainWindowVisible = true
            model.session.seek(to: 0); model.updateMainLyricSelection()
            #expect(model.mainLyricIndex == 0)
            model.mainWindowVisible = false
            for index in 1...8 {
                model.session.seek(to: Double(index)); model.updateMainLyricSelection()
                #expect(model.mainLyricIndex == 0 && model.session.currentLineIndex == index)
                #expect(model.playbackControlPosition == 0)
                #expect(!model.overlayUsesCompactPresentation)
            }
            model.mainWindowVisible = true
            #expect(model.mainLyricIndex == 8 && model.playbackControlPosition == 8)
        }
    }

    @Test func compactArtworkAndTitleGroupAreCenteredInBothDirections() throws {
        try fixture { model in
            model.preferences.reduceMotion = true
            model.session.use(.init(plainText: "Instrumental"), persist: false)
            model.artwork = NSImage(size: .init(width: 64, height: 64), flipped: false) { rect in
                NSColor.white.setFill(); rect.fill(); return true
            }
            for width in [320.0, 400.0, 620.0, 1000.0] {
                model.preferences.overlayWidth = width
                let cardWidth = width, height = OverlaySongCardLayout(width: width,
                    title: model.session.track?.title, artist: model.session.track?.artist).height
                let view = OverlayView(model: model, viewport: .init(width: cardWidth))
                    .frame(width: cardWidth, height: height).background(.black).environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: view); renderer.scale = 1
                let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                let ink = try whiteInkBounds(bitmap)
                #expect(abs(ink.midX - cardWidth / 2) <= 2)
                #expect(abs(ink.midY - height / 2) <= 2)
            }
        }
    }

    @Test func songCardHeightUsesArtworkAndAtMostTwoTitleLinesAtEveryWidth() {
        let longTitle = String(repeating: "A long title with featured musicians and a second verse ", count: 5)
        for width in [320.0, 620.0, 1000.0] {
            let emptyArtist = OverlaySongCardLayout(width: width, title: "Short", artist: "")
            let short = OverlaySongCardLayout(width: width, title: "Short", artist: "Artist")
            let long = OverlaySongCardLayout(width: width, title: longTitle, artist: "Artist")
            #expect(emptyArtist.height == ceil(emptyArtist.artwork + 36))
            #expect(short.height == ceil(short.artwork + 36))
            #expect(long.height > short.height)
            #expect(short.height < 108 + 12 * min(1, (width - 320) / 400))
            #expect(abs(long.textWidth - (width - 60 - long.artwork - long.spacing)) < 0.001)
        }
    }

    @Test func artistCompletionResizesSongCardWithoutChangingItsTopAnchor() async throws {
        _ = NSApplication.shared
        let suite = "LyricsXTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        prefs.reduceMotion = true
        prefs.hideWhenPaused = false
        prefs.overlayWidth = 320
        let model = AppModel(repository: PendingOverlayRepository(), preferences: prefs)
        defer { model.stop() }
        let title = String(repeating: "A long title for two lines ", count: 4)
        let first = Track(playerID: "test", playerName: "Test", title: title)
        model.session.accept(.init(track: first, position: 0, isPlaying: false), shouldSearch: false)
        model.session.use(.init(plainText: "Instrumental"), persist: false)
        let overlay = OverlayController(model: model, frameAutosaveName: nil)
        defer { overlay.stop() }
        let before = overlay.panel.frame
        #expect(abs(before.height - OverlaySongCardLayout(width: 320, title: title).height) < 0.5)
        let revision = model.session.trackRevision
        var filled = first
        filled.artist = "Artist and Orchestra"
        model.session.accept(.init(track: filled, position: 0, isPlaying: false), shouldSearch: false)
        try await Task.sleep(for: .milliseconds(40))
        let after = overlay.panel.frame
        #expect(model.session.trackRevision == revision)
        #expect(after.height > before.height)
        #expect(abs(after.height - OverlaySongCardLayout(width: 320,
            title: title, artist: filled.artist).height) < 0.5)
        #expect(abs(after.maxY - before.maxY) < 0.5)
    }

    @Test func longSongTitlesFitTheFullWidthInformationCard() throws {
        try fixture { model in
            model.preferences.reduceMotion = true
            model.session.accept(.init(track: .init(playerID: "test", playerName: "Test",
                title: "A Long Song Title With A Second Line And Featured Musicians", artist: "Several Artists & Orchestra"),
                position: 0, isPlaying: false), shouldSearch: false)
            model.session.use(.init(plainText: "Instrumental"), persist: false)
            for width in [320.0, 620, 1000] {
                model.preferences.overlayWidth = width
                let card = OverlaySongCardLayout(width: width,
                    title: model.session.track?.title, artist: model.session.track?.artist)
                let renderer = ImageRenderer(content: OverlayView(model: model, viewport: .init(width: width))
                    .frame(width: width, height: card.height).background(.black).environment(\.colorScheme, .dark))
                renderer.scale = 1
                let ink = try whiteInkBounds(NSBitmapImageRep(cgImage: try #require(renderer.cgImage)))
                #expect(ink.minX >= 24 && ink.maxX <= width - 24)
                #expect(ink.minY >= 16 && ink.maxY <= card.height - 16)
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LYRICSX_SONG_CARD_QA"] == "1"))
    func captureNativeSongCardsWithoutWaveform() async throws {
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: "/tmp/lyricsx-song-card-qa", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let titles = ["short": "A song", "long": String(repeating: "A long title with featured musicians ", count: 4)]
        for width in [320.0, 620.0, 1000.0] {
            for (kind, title) in titles {
                let suite = "LyricsXSongCardQA-" + UUID().uuidString
                let defaults = try #require(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }
                let prefs = Preferences(defaults: defaults)
                prefs.overlayVisible = true
                prefs.hideWhenPaused = false
                prefs.overlayWidth = width
                prefs.overlayWaveformEnabled = false
                prefs.overlayAppearance = .glass
                prefs.overlayTheme = .dark
                prefs.reduceMotion = true
                let model = AppModel(repository: PendingOverlayRepository(), preferences: prefs)
                model.session.accept(.init(track: .init(playerID: "qa", playerName: "QA",
                    title: title, artist: "Artist and Orchestra"), position: 0, isPlaying: false), shouldSearch: false)
                model.session.use(.init(plainText: "Instrumental"), persist: false)
                let overlay = OverlayController(model: model, frameAutosaveName: nil,
                    pointerLocation: { NSPoint(x: -10000, y: -10000) })
                overlay.panel.orderFrontRegardless()
                try await Task.sleep(for: .milliseconds(100))
                let expected = OverlaySongCardLayout(width: width, title: title,
                    artist: "Artist and Orchestra").height
                #expect(abs(overlay.panel.frame.height - expected) <= 1)
                let root = try #require(overlay.panel.contentView)
                root.layoutSubtreeIfNeeded()
                let bitmap = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
                root.cacheDisplay(in: root.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: directory.appendingPathComponent("song-\(Int(width))-\(kind).png"))
                overlay.stop(); model.stop()
            }
        }
    }
}

@Test func windowRenderingStopsBeforeMinimizingAndRestartsWhenShown() {
    var main = WindowRenderActivity(), overlay = WindowRenderActivity()
    #expect(main.update(event: nil, visible: true, miniaturized: false, exposed: true) == true)
    #expect(main.update(event: NSWindow.willMiniaturizeNotification, visible: true, miniaturized: false, exposed: true) == false)
    #expect(main.update(event: NSWindow.didChangeOcclusionStateNotification, visible: true, miniaturized: false, exposed: true) == false)
    #expect(overlay.update(event: nil, visible: true, miniaturized: false, exposed: true) == true)
    #expect(main.update(event: NSWindow.didMiniaturizeNotification, visible: true, miniaturized: true, exposed: false) == false)
    #expect(main.update(event: NSWindow.didDeminiaturizeNotification, visible: true, miniaturized: false, exposed: true) == true)
    #expect(main.update(event: NSWindow.willCloseNotification, visible: true, miniaturized: false, exposed: true) == false)
    #expect(main.update(event: nil, visible: false, miniaturized: false, exposed: false) == false)
    #expect(main.update(event: NSWindow.didBecomeKeyNotification, visible: true, miniaturized: false, exposed: true) == true)
}

@MainActor @Test func disappearingLyricsLeaveForTheCardOnAShortDeadlineWithoutReplayingTheHeader() throws {
    let suite = "LyricsXTests-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(repository: PendingOverlayRepository(), preferences: Preferences(defaults: defaults))
    defer { model.stop() }
    model.session.accept(.init(track: .init(playerID: "test", playerName: "Test", title: "Gap"), position: 1, isPlaying: false), shouldSearch: false)
    model.session.use(.init(lines: [.init(id: 0, time: 0, text: "Before"), .init(id: 1, time: 2, text: ""), .init(id: 2, time: 5, text: "After")]), persist: false)
    let presentation = OverlayPresentation(); defer { presentation.stop() }
    presentation.update(model: model, at: 10)
    model.session.seek(to: 2)
    presentation.update(model: model, at: 11)
    #expect(presentation.held?.index == 0 && presentation.preparingSince == 11)
    presentation.finishIfDue(model: model, at: 11.161)
    #expect(presentation.held == nil && model.overlayUsesCompactPresentation)
    presentation.update(model: model, at: 11.2)
    #expect(presentation.held == nil)
}
