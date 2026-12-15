import SwiftUI
import AppKit
import LyricsXCore

struct LyricTypographySettings: View {
    @Bindable var preferences: Preferences
    @State private var previewWidth = 460.0
    private static let fonts = NSFontManager.shared.availableFonts.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    private static let fontTitles = Dictionary(uniqueKeysWithValues: fonts.map { ($0, NSFont(name: $0, size: 13)?.displayName ?? $0) })
    private static let sample = LyricsDocument(lines: [
        .init(id: 0, time: 0, text: "海风把窗帘吹向你",
              translation: "The sea breeze lifts the curtain your way"),
        .init(id: 1, time: 10, text: "我听见潮水在倒数")])

    var body: some View {
        SettingsCard(title: "悬浮窗预览 · 示例歌词") {
            GeometryReader { geometry in
                let width = max(200, geometry.size.width - 32)
                OverlayLyricsContent(preferences: preferences, document: Self.sample, index: 0,
                    lyricTime: { 2 }, playing: false, visible: true, adaptiveCanvasWidth: width)
                    .padding(16)
                    .onAppear { previewWidth = width }
                    .onChange(of: width) { _, value in previewWidth = value }
            }.frame(height: OverlayTextMeasure.height(document: Self.sample, index: 0,
                    preferences: preferences, maximumWidth: previewWidth + 60) - OverlayLayoutMetrics.chromeHeight + 32)
                .background(LinearGradient(colors: [Color(red: 0.38, green: 0.18, blue: 0.25), Color(red: 0.13, green: 0.09, blue: 0.19)], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 16))
                .environment(\.colorScheme, .dark)
                .padding(16)

            HStack {
                Text("歌词字体")
                Spacer()
                Picker("歌词字体", selection: $preferences.lyricFontName) {
                    Text("系统字体").tag("")
                    if !preferences.lyricFontName.isEmpty && !Self.fonts.contains(preferences.lyricFontName) {
                        Text("\(preferences.lyricFontName)（未安装）").tag(preferences.lyricFontName)
                    }
                    ForEach(Self.fonts, id: \.self) { name in
                        Text(Self.fontTitles[name] ?? name).tag(name)
                    }
                }.labelsHidden().frame(width: 220)
            }.padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            HStack {
                Text("跟随封面主题色")
                Spacer()
                Toggle("跟随封面主题色", isOn: $preferences.followArtworkColors).labelsHidden().toggleStyle(.switch)
            }.padding(.horizontal, 16).padding(.vertical, 10)
            if preferences.followArtworkColors {
                HStack(spacing: 12) {
                    ForEach(Array([preferences.artworkTheme?.accent ?? "BFC7D5", preferences.typography.primaryHex,
                             preferences.artworkTheme?.unsung ?? "757575"].enumerated()), id: \.offset) { item in
                        RoundedRectangle(cornerRadius: 8).fill(LyricTypography.color(item.element)).frame(width: 40, height: 30)
                    }
                    Text(preferences.artworkTheme == nil ? "等待封面 · 中性配色" : "封面主题 / 已唱 / 未唱")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(16)
                WordColorPreview(preferences: preferences).padding(16)
            }
            Group {
            Divider()
            HStack {
                Text("当前歌词颜色")
                Spacer()
                ColorPicker("当前歌词颜色", selection: Binding(get: { preferences.typography.primary }, set: {
                    preferences.lyricPrimaryColor = LyricTypography.hex($0)
                }), supportsOpacity: false).labelsHidden()
            }
            Divider()
            HStack {
                Text("翻译与下一句颜色")
                Spacer()
                ColorPicker("辅助文字颜色", selection: Binding(get: { preferences.typography.secondary }, set: {
                    preferences.lyricSecondaryColor = LyricTypography.hex($0)
                }), supportsOpacity: false).labelsHidden()
            }
            Divider()
            HStack {
                Text("逐字独立配色")
                Spacer()
                Toggle("逐字独立配色", isOn: $preferences.separateWordColors).toggleStyle(.switch).labelsHidden()
            }
            }.padding(.horizontal, 16).padding(.vertical, 5).disabled(preferences.followArtworkColors)
            if preferences.separateWordColors && !preferences.followArtworkColors {
                SettingRow(title: "已唱到的颜色", detail: "进度经过的文字，以及正在唱的文字中已高亮的部分。") {
                    ColorPicker("已唱到的颜色", selection: Binding(get: { LyricTypography.color(preferences.sungWordColor) }, set: {
                        preferences.sungWordColor = LyricTypography.hex($0)
                    }), supportsOpacity: false).labelsHidden()
                }
                SettingRow(title: "未唱到的颜色", detail: "当前句中尚未唱到的文字，不会再额外调暗。") {
                    ColorPicker("未唱到的颜色", selection: Binding(get: { LyricTypography.color(preferences.unsungWordColor) }, set: {
                        preferences.unsungWordColor = LyricTypography.hex($0)
                    }), supportsOpacity: false).labelsHidden()
                }
                WordColorPreview(preferences: preferences).padding(16)
            }
            HStack {
                DisclosureGroup("字体与配色说明") {
                    Text("字体缺失时自动回退。封面主题色会暂时替代手动配色。默认玻璃配色会自动优化对比度。逐字配色仅在有时间标记时生效。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("恢复字体与颜色") {
                    preferences.lyricFontName = ""
                    preferences.lyricPrimaryColor = "FFFFFF"
                    preferences.lyricSecondaryColor = "FFFFFF"
                    preferences.followArtworkColors = false
                    preferences.separateWordColors = false
                    preferences.sungWordColor = "FFFFFF"
                    preferences.unsungWordColor = "757575"
                }
            }.padding(16)
        }
    }
}

private struct WordColorPreview: View {
    let preferences: Preferences
    @State private var visible = false
    @State private var anchor = ProcessInfo.processInfo.systemUptime
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let line = LyricLine(id: 0, time: 0, text: "逐字颜色 · Color preview", words: [
        .init(text: "逐字", start: 0, end: 1.5), .init(text: "颜色 · ", start: 1.5, end: 3),
        .init(text: "Color ", start: 3, end: 4.5), .init(text: "preview", start: 4.5, end: 6)])
    var body: some View {
        LyricRenderTimeline(running: visible && !reduceMotion && !preferences.reduceMotion, sampledTime: 2.2,
            preciseTime: { (ProcessInfo.processInfo.systemUptime - anchor).truncatingRemainder(dividingBy: 7) }) { time in
            WordHighlight(line: Self.line, time: time, active: true, text: Self.line.text,
                effects: .init(lift: false, glow: false, hdr: false))
                .environment(\.lyricWordColors, preferences.typography.wordColors)
                .font(preferences.typography.font(size: 26))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 90).padding(16)
                .background(.black.opacity(0.85), in: .rect(cornerRadius: 18))
                .environment(\.colorScheme, .dark)
        }
        .environment(\.lyricFrameRateLimit, 30)
        .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
        .onDisappear { visible = false }
        .accessibilityLabel("逐字配色动态预览")
    }
}
