import SwiftUI
import LyricsXCore

struct MainView: View {
    @Bindable var model: AppModel
    var showMain: (() -> Void)?
    var showSettings: (() -> Void)?
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            if !model.immersive { MainAmbientBackground(model: model) }
            if let surface = MotionSurface.resolve(fullScreen: model.immersive, flow: model.preferences.flowBackground) {
                PlaybackBackground(model: model, surface: surface)
            }
            if model.immersive {
                ImmersivePlayer(model: model)
            } else {
                VStack(spacing: 0) {
                    header
                    NowPlayingView(model: model)
                    footer
                }
            }
        }.foregroundStyle(.primary)
            .frame(minWidth: 520, minHeight: 420)
            .background(WindowVisibilityReader { model.mainWindowVisible = $0 })
            .onAppear {
                if let showMain { model.showMainWindow = showMain }
            }
            .sheet(isPresented: $model.showSearch) { SearchView(model: model) }
            .sheet(isPresented: $model.showLibrary) { LibraryView(model: model) }
            .alert("LyricsX Next", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) { Button("好") { model.message = nil } } message: { Text(model.message ?? "") }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first, ["lrc", "lrcx", "txt"].contains(url.pathExtension.lowercased()) else { return false }
                model.importLyrics(url); return true
            }
    }
    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "quote.bubble.fill").font(.system(size: 15)).foregroundStyle(Color.primary.opacity(0.85))
            Text("LyricsX Next").font(.system(size: 14, weight: .semibold)).tracking(-0.3)
            Spacer()
            HStack(spacing: 9) {
                Toggle(isOn: Binding(get: { model.preferences.flowBackground },
                                      set: { model.preferences.flowBackground = $0 })) {
                    Label {
                        Text("流光")
                    } icon: {
                        WindowFlowIcon(model: model)
                    }.font(.system(size: 12, weight: .medium))
                }
                .toggleStyle(.button).buttonStyle(.plain).labelStyle(.titleAndIcon)
                .foregroundStyle(Color.primary.opacity(model.preferences.flowBackground ? 1 : 0.65))
                .padding(.horizontal, 10).frame(height: 28)
                .background(Color.primary.opacity(model.preferences.flowBackground ? 0.13 : 0.035), in: .capsule)
                .help(model.preferences.flowBackground && model.preferences.musicReactive && model.session.isPlaying && !model.rhythmStatus.isEmpty ? model.rhythmStatus : "主窗口流光 · 只影响普通窗口").accessibilityLabel("主窗口流光")
                SymbolButton(symbol: "arrow.up.left.and.arrow.down.right", help: "沉浸全屏 ⌃⌘F", ink: .primary) { model.toggleStage?() }
                SymbolButton(symbol: "magnifyingglass", help: "搜索歌词 ⌘F", ink: .primary) { model.showSearch = true }
                SymbolButton(symbol: "books.vertical", help: "歌词资料库", ink: .primary) { model.showLibrary = true }
                SymbolButton(symbol: "rectangle.on.rectangle", help: "显示或隐藏悬浮歌词", active: model.preferences.overlayVisible, ink: .primary) { model.setOverlayVisible(!model.preferences.overlayVisible) }
                SymbolButton(symbol: "slider.horizontal.3", help: "设置 ⌘,", ink: .primary) {
                    if let showSettings { showSettings() } else { openSettings(); NSApp.activate() }
                }
            }
        }.padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 10)
    }
    private var footer: some View {
        HStack(spacing: 7) {
            MainPlayingIndicator(model: model).foregroundStyle(Color(red: 0.97, green: 0.50, blue: 0.57))
            Text(model.session.track?.playerName ?? "等待播放").font(.system(size: 11, weight: .medium))
            if model.session.track != nil {
                Text("·").foregroundStyle(Color.primary.opacity(0.2))
                Text(model.session.isPlaying ? "实时同步" : "已暂停").font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.68))
            }
            Spacer()
            if model.preferences.showCountdown, let cue = model.session.countdown {
                Text(cue.label).monospacedDigit().foregroundStyle(.primary).lineLimit(1)
            } else if model.session.isSearching {
                ProgressView().controlSize(.mini)
                Text(model.session.document == nil ? "正在加载歌词…" : "正在加载更多版本…")
                    .font(.system(size: 11)).lineLimit(1).foregroundStyle(Color.primary.opacity(0.6))
            } else if let error = model.playerError ?? model.session.persistenceError {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help(error)
                Text(error).font(.system(size: 11)).lineLimit(1).foregroundStyle(Color.primary.opacity(0.6)).frame(maxWidth: 290)
            } else if let doc = model.session.document {
                Text(doc.source).font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.68))
                if doc.hasWordTiming { Text("逐字").font(.system(size: 9, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 3).background(Color.primary.opacity(0.07), in: .capsule) }
            }
            if let doc = model.session.document, doc.isSynced {
                Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1, height: 14).padding(.horizontal, 12)
                Button { model.session.adjustOffset(by: -100) } label: { Image(systemName: "minus").frame(width: 32, height: 32).contentShape(.rect) }
                    .help("歌词延后 0.1 秒").accessibilityLabel("歌词延后 0.1 秒")
                Button { model.session.resetOffset() } label: { Text(String(format: "%+.1f s", Double(doc.offsetMilliseconds) / 1000)).monospacedDigit().frame(width: 50, height: 32).contentShape(.rect) }
                    .help(String(format: "重置单曲偏移；通用 %+.3f 秒，合计 %+.3f 秒。正值提前。", Double(model.session.globalOffsetMilliseconds) / 1000, Double(model.session.effectiveOffsetMilliseconds) / 1000))
                Button { model.session.adjustOffset(by: 100) } label: { Image(systemName: "plus").frame(width: 32, height: 32).contentShape(.rect) }
                    .help("歌词提前 0.1 秒").accessibilityLabel("歌词提前 0.1 秒")
            }
        }.font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.78))
            // Loading, instrumental and synced tracks occupy the same footer.
            // Otherwise removing the offset controls briefly adds 18pt to the
            // player, moving artwork and transport twice on every track change.
            .frame(height: 32)
            .padding(.horizontal, 20).padding(.vertical, 8)
            .background(.black.opacity(0.035))
    }
}

private struct MainPlayingIndicator: View {
    let model: AppModel
    var body: some View {
        PlayingIndicator(playing: model.mainWindowVisible && model.session.isPlaying,
                         appReduceMotion: model.preferences.reduceMotion)
    }
}

/// Window visibility affects background activity, not the entire main hierarchy.
private struct MainAmbientBackground: View {
    let model: AppModel
    var body: some View {
        AmbientBackground(artwork: model.artwork, reduced: model.preferences.reduceMotion,
                          active: model.mainWindowVisible)
    }
}

/// Read the same envelope as the background. No second audio lease and
/// no display-rate invalidations of the player or the lyric list.
private struct WindowFlowIcon: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let p = model.preferences
        let listening = p.flowBackground && p.musicReactive && model.mainWindowVisible &&
            model.session.isPlaying && !p.reduceMotion && !reduced && model.rhythmStatus.isEmpty &&
            !model.showSearch && !model.showLibrary
        Group {
            if listening {
                TimelineView(.animation(minimumInterval: 1.0 / 15)) { _ in
                    let meter = model.rhythmMeter
                    let level = min(1, 0.46 * meter.energy + 0.77 * meter.pulse)
                    Image(systemName: "water.waves")
                        .scaleEffect(x: 1, y: 0.74 + 0.58 * level)
                        .opacity(0.69 + 0.31 * level)
                }
            } else {
                Image(systemName: "water.waves")
            }
        }.frame(width: 16, height: 16)
    }
}
