import AppKit
import SwiftUI
import Testing
@testable import LyricsXApp

@MainActor struct StageRenderTests {
    // Fixed-size render samples for visual inspection. These timings include
    // AppKit readback, and do not measure display refresh rate.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LYRICSX_FIELD_QA"] != nil))
    func sampleNativeBackgrounds() throws {
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LYRICSX_FIELD_QA"]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = NSSize(width: 1152, height: 720)
        let win = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        let host = NSHostingView(rootView: StageField(style: .aurora))
        win.contentView = host
        win.orderBack(nil)
        for style in StageStyle.allCases {
            let palette = StagePalette(style: style, theme: nil)
            var samples: [Double] = []
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            for frame in 0..<32 {
                let start = ProcessInfo.processInfo.systemUptime
                host.rootView = StageField(style: style, time: 3 + Double(frame) / 60, energy: 0.4, pulse: 0.22,
                                           bands: [0.8, 0.1, 0.3, 0.2], palette: palette)
                host.layoutSubtreeIfNeeded()
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if frame >= 4 { samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000) }
            }
            print("Field \(style.rawValue) \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) median ms \(samples.sorted()[samples.count / 2])")
            try #require(bitmap.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent(style.rawValue + ".png"))
        }
    }
}
