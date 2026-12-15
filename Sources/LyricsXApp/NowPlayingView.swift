import SwiftUI
import LyricsXCore

struct NowPlayingView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 780 || geometry.size.height < 430
            let layout = compact ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 0))
            if model.session.track == nil {
                // The lyric empty state already has playback actions. A second
                // placeholder cover/player column duplicated the message.
                LyricsScrollView(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                layout {
                    playerPane(compact: compact, size: geometry.size)
                    // Keep one lyric viewport across the compact/expanded boundary.
                    // Its own song/document ID still resets browsing on a real change.
                    LyricsScrollView(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, compact ? 22 : 0)
                .padding(.top, compact ? 8 : 0)
            }
        }
    }

    @ViewBuilder private func playerPane(compact: Bool, size: CGSize) -> some View {
        if compact {
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    CoverArtwork(artwork: model.artwork, animated: !model.preferences.reduceMotion && !reduceMotion,
                        loading: model.artworkLoading, managedHandover: true,
                        showsPlaceholderSymbol: model.session.track == nil).frame(width: 64)
                    ZStack(alignment: .leading) {
                        CompactTrackMetadata(track: model.session.track).id(model.session.trackRevision)
                            .transition(reduceMotion || model.preferences.reduceMotion ? .identity : .artworkBlur)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .animation(reduceMotion || model.preferences.reduceMotion ? nil : .easeInOut(duration: 0.45), value: model.session.trackRevision)
                    playbackButtons(compact: true)
                }
                PlaybackProgressView(model: model)
            }
        } else {
            expandedPane(size)
        }
    }

    private func expandedPane(_ size: CGSize) -> some View {
        let columnWidth = min(330, max(220, size.width * 0.31))
        return PlayerColumnLayout {
            CoverArtwork(artwork: model.artwork, animated: !model.preferences.reduceMotion && !reduceMotion,
                        loading: model.artworkLoading, managedHandover: true,
                        showsPlaceholderSymbol: model.session.track == nil)
                .shadow(color: .black.opacity(model.session.isPlaying ? 0.35 : 0.24),
                    radius: model.session.isPlaying ? 30 : 22,
                    y: model.session.isPlaying ? 20 : 12)
                .animation(model.preferences.reduceMotion || reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.8), value: model.session.isPlaying)
            ZStack(alignment: .topLeading) {
                TrackMetadata(track: model.session.track).id(model.session.trackRevision)
                    .transition(model.preferences.reduceMotion || reduceMotion ? .identity : .artworkBlur)
            }
                .animation(model.preferences.reduceMotion || reduceMotion ? nil : .easeInOut(duration: 0.45), value: model.session.trackRevision)
            PlayerTransportLayout {
                PlaybackProgressView(model: model)
                playbackButtons(compact: false).frame(maxWidth: .infinity)
            }
        }.frame(width: columnWidth, height: max(0, size.height - 40))
            .padding(.horizontal, 28).padding(.vertical, 20)
            .overlay(alignment: .trailing) {
                Rectangle().fill(LinearGradient(colors: [.clear, Color.primary.opacity(0.08), .clear], startPoint: .top, endPoint: .bottom))
                    .frame(width: 1).padding(.vertical, 30)
            }
    }
    private func playbackButtons(compact: Bool) -> some View {
                HStack(spacing: compact ? 12 : 30) {
                    Button { model.skip(next: false) } label: { Image(systemName: "backward.fill").font(.system(size: compact ? 18 : 23)) }.accessibilityLabel("上一首")
                    Button { model.playPause() } label: {
                        Image(systemName: model.session.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: compact ? 22 : 27))
                            .contentTransition(model.preferences.reduceMotion || reduceMotion ? .identity : .symbolEffect(.replace))
                            .frame(width: 40, height: 42)
                    }.accessibilityLabel(model.session.isPlaying ? "暂停" : "播放")
                    Button { model.skip(next: true) } label: { Image(systemName: "forward.fill").font(.system(size: compact ? 18 : 23)) }.accessibilityLabel("下一首")
                }.buttonStyle(.plain).disabled(model.session.track == nil)
    }
}

private struct PlaybackProgressView: View {
    let model: AppModel
    @State private var scrubPosition: Double?
    private var position: Double { scrubPosition ?? model.playbackControlPosition }
    var body: some View {
        VStack(spacing: 4) {
                    Slider(value: Binding(get: { position }, set: { scrubPosition = $0 }), in: 0...max(1, model.session.track?.duration ?? 1), onEditingChanged: { editing in
                        if !editing, let position = scrubPosition { model.seek(position); scrubPosition = nil }
                    }).tint(Color.primary.opacity(0.8)).controlSize(.mini).disabled((model.session.track?.duration ?? 0) <= 0)
                        .accessibilityLabel("播放进度")
                        .onChange(of: model.session.trackRevision) { _, _ in scrubPosition = nil }
                    HStack {
                        Text(timeString(position))
                        Spacer()
                        Text("−" + timeString(max(0, (model.session.track?.duration ?? 0) - position)))
                    }.font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Color.primary.opacity(0.58))
        }
    }
}

struct LyricsScrollView: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private struct ContentID: Hashable, Sendable {
        var track: UInt64
        var document: UUID?
    }
    var body: some View {
        // Browsing, pending return timers and native scroll offsets belong to
        // this song/version. Line changes keep the same view and animation.
        let display = model.mainLyricPresentation.held ?? MainLyricSnapshot(model: model)
        let identity = ContentID(track: display.trackRevision, document: display.document?.id)
        LyricsScrollContent(model: model, display: display)
            .id(identity)
            // Keep this modifier outside document identity so the incoming
            // song clears from blur. Same-song candidate upgrades do not
            // replay it, and the display clock stops when the window hides.
            .lyricArrival(trigger: display.arrivalIdentity,
                reduced: model.preferences.reduceMotion || systemReduceMotion,
                distance: 3, duration: 0.52, blurRadius: 3.5,
                visible: { model.mainWindowVisible })
    }
}

private struct LyricsScrollContent: View {
    @Bindable var model: AppModel
    let display: MainLyricSnapshot
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    private var typography: LyricTypography { model.preferences.mainTypography(colorScheme: colorScheme) }
    @State private var browsing = false
    @State private var position = ScrollPosition(edge: .top)
    @State private var grouping = MainLyricRows.Cache()
    @State private var followState = MainLyricFollowState()
    @State private var returnTask: Task<Void, Never>?
    @Environment(\.openWindow) private var openWindow
    private var reduced: Bool { systemReduceMotion || model.preferences.reduceMotion }
    private var live: Bool { display.trackRevision == model.session.trackRevision }
    var body: some View {
        ZStack(alignment: .bottom) {
            if let doc = display.document {
                if display.placeholder {
                    trackTitlePlaceholder
                } else if doc.isSynced {
                    syncedLyrics(doc)
                } else {
                    ScrollView { Text(model.preferences.text(doc.plainText ?? "")).font(typography.font(size: 26)).foregroundStyle(typography.primary).lineSpacing(16).frame(maxWidth: .infinity, alignment: .leading).padding(45).textSelection(.enabled) }
                        .scrollPosition($position)
                        .safeAreaInset(edge: .top) { Text("此歌词暂无时间轴").font(.caption).foregroundStyle(.secondary).padding(12) }
                }
            } else if display.track == nil {
                VStack(spacing: 22) {
                    emptyState(symbol: "waveform", title: "未在播放", detail: "打开播放器并播放歌曲。")
                        .frame(height: 175)
                    HStack(spacing: 12) {
                        Button("打开 Apple Music") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Music.app")) }.buttonStyle(.glass)
                        Button("预览动效") { if let show = model.showPreviewWindow { show() } else { openWindow(id: "preview") } }.buttonStyle(.glass)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                trackTitlePlaceholder
            }
            Button { browsing = false } label: { Label("回到当前歌词", systemImage: "location.fill") }
                .buttonStyle(.glass).padding(.bottom, 20)
                .opacity(browsing ? 1 : 0)
                .allowsHitTesting(browsing)
                .disabled(!browsing)
                .accessibilityHidden(!browsing)
                .animation(reduced ? nil : .easeInOut(duration: 0.16), value: browsing)
        }.onDisappear { returnTask?.cancel(); returnTask = nil }
    }
    private var trackTitlePlaceholder: some View {
        VStack(spacing: 18) {
            Text(display.track?.title ?? "LyricsX Next")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.9)).lineLimit(2).multilineTextAlignment(.center)
                .accessibilityLabel("当前歌曲：\(display.track?.title ?? "LyricsX Next")")
            if !live {
                EmptyView()
            } else if model.lyricsBlocked {
                placeholderStatus("此歌曲歌词已停用", action: "恢复搜索") { model.restoreLyricsSearch() }
            } else if model.session.isSearching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载歌词…").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            } else if model.session.document == nil {
                switch model.session.phase {
                case .failed(let error):
                    placeholderStatus("歌词搜索失败", action: "重试") { model.refreshLyrics() }
                        .help(error)
                case .notFound:
                    placeholderStatus("未找到歌词", action: "手动搜索") { model.showSearch = true }
                default:
                    EmptyView()
                }
            }
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func placeholderStatus(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(.secondary)
            Button(action, action: perform).buttonStyle(.glass)
        }.font(.system(size: 13))
    }

    private func emptyState(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: symbol).font(.system(size: 42, weight: .ultraLight)).foregroundStyle(Color.primary.opacity(0.4))
            Text(title).font(.system(size: 23, weight: .medium))
            Text(detail).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.4))
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func syncedLyrics(_ doc: LyricsDocument) -> some View {
        GeometryReader { geometry in
            let placement = model.preferences.mainLyricPlacement
            let insets = placement.insets(viewportHeight: geometry.size.height)
            let rows = grouping.rows(for: doc, preferences: model.preferences)
            let cue = live ? model.mainLyricIndex : display.index
            let input = MainLyricFollowInput(index: rows.row(at: cue),
                browsing: browsing, reduced: reduced,
                layout: .init(viewport: geometry.size, position: placement,
                    primaryFontSize: model.preferences.mainLyricFontSize,
                    translationFontSize: model.preferences.mainTranslationFontSize,
                    showTranslation: model.preferences.showTranslation, showRomanization: model.preferences.showRomanization,
                    fontName: model.preferences.lyricFontName, conversion: model.preferences.conversion))
            let duration = LyricMotion.followResponse(lines: rows.starts, index: input.index)
            let content = ForEach(rows.starts.indices, id: \.self) { row in
                lyricRow(row, rows: rows, cue: cue, doc: doc, width: geometry.size.width, duration: duration).id(row)
            }
            ScrollView {
                // Lazy height corrections can reverse an in-flight scroll
                // when a wrapped verse follows a short line. Measure ordinary
                // songs up front, but bound the cost for long transcripts.
                Group {
                    if rows.starts.count <= 128 {
                        VStack(alignment: .leading, spacing: 26) { content }
                            .scrollTargetLayout()
                    } else {
                        LazyVStack(alignment: .leading, spacing: 26) { content }
                            .scrollTargetLayout()
                    }
                }
                .padding(.horizontal, geometry.size.width < 440 ? 22 : 36)
                .padding(.top, insets.top)
                .padding(.bottom, insets.bottom)
            }
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    browsing = true; returnTask?.cancel(); returnTask = nil
                } else if phase == .idle, browsing {
                    returnTask?.cancel()
                    returnTask = Task {
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        guard !Task.isCancelled else { return }
                        browsing = false
                    }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: placement.topFadeEnd), .init(color: .black, location: placement.bottomFadeStart), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .onChange(of: input, initial: true) { previous, current in
                guard let policy = current.policy(comparedTo: previous) else { return }
                returnTask?.cancel(); returnTask = nil
                follow(doc, animated: policy.animated, force: policy.force, returning: policy.returning)
            }
            .modifier(MainLyricVisibility(model: model) { visible in
                returnTask?.cancel(); returnTask = nil
                if visible {
                    if browsing { browsing = false }
                    else { follow(doc, animated: false, force: true) }
                }
            })
        }
    }
    private func follow(_ doc: LyricsDocument, animated: Bool, force: Bool = false, returning: Bool = false) {
        guard model.mainWindowVisible, live else { return }
        // A newly loaded document can arrive before the cached UI selection.
        // Resolve once against its own timeline, including the prelude (nil).
        let rows = grouping.rows(for: doc, preferences: model.preferences)
        let cue = doc.index(at: model.session.position, globalOffsetMilliseconds: model.session.globalOffsetMilliseconds)
        let index = rows.row(at: cue)
        guard let request = followState.request(index: index, lines: rows.starts, animated: animated && !reduced,
                                               force: force, returning: returning) else { return }
        let animation = request.duration.map { Animation.timingCurve(0.22, 0, 0.18, 1, duration: $0) }
        withAnimation(animation) {
            // Before the first timestamp, anchor that first row too. Scrolling
            // to the top only accounts for padding, not the row's own height.
            if !rows.starts.isEmpty {
                position.scrollTo(id: index ?? 0, anchor: model.preferences.mainLyricPlacement.anchor)
            }
            else { position.scrollTo(edge: .top) }
        }
    }
    private func lyricRow(_ row: Int, rows: MainLyricRows, cue: Int?, doc: LyricsDocument, width: Double, duration: Double) -> some View {
        let range = rows.range(of: row)
        let current = rows.row(at: cue)
        let appearance = MainLyricRowAppearance(index: row, current: current, browsing: browsing, reduced: reduced)
        let index = cue.flatMap { range.contains($0) ? $0 : nil } ?? range.upperBound
        let line = doc.lines[index]
        let gap = AppModel.isLyricGap(line.text)
        let subtitles = model.preferences.lyricSubtitles(line)
        let text = gap ? "•••" : model.preferences.text(line.text)
        let arrival = appearance.active && range.lowerBound != range.upperBound
            ? LyricLinePresentation.incremental(lines: doc.lines, index: index, transform: model.preferences.text) : nil
        return Button {
            guard live else { return }
            model.seek(doc.seekPosition(for: doc.lines[range.lowerBound], globalOffsetMilliseconds: model.session.globalOffsetMilliseconds)); browsing = false
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                Group {
                    if live {
                        LiveLyricText(session: model.session, line: line, document: doc, active: appearance.active, rendering: { model.mainWindowVisible && !model.showSearch && !model.showLibrary },
                              text: text, effects: model.preferences.lyricEmphasis, arrival: arrival)
                    } else {
                        WordHighlight(line: line, time: doc.lyricTime(for: display.position, globalOffsetMilliseconds: display.globalOffsetMilliseconds), active: appearance.active,
                            text: text, effects: model.preferences.lyricEmphasis, arrival: arrival)
                    }
                }
                    .environment(\.lyricWordColors, typography.wordColors)
                    .font(typography.font(size: model.preferences.mainLyricFontSize * min(1, max(0.8, width / 480)), weight: .bold)).tracking(-0.4).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(typography.primary.opacity(appearance.primaryOpacity))
                if let reading = subtitles.reading {
                    Text(reading).font(.system(size: model.preferences.mainTranslationFontSize, weight: .medium, design: .rounded))
                        .foregroundStyle(typography.secondary.opacity(appearance.translationOpacity)).fixedSize(horizontal: false, vertical: true)
                }
                if let translation = subtitles.translation {
                    Text(translation).font(typography.font(size: model.preferences.mainTranslationFontSize, weight: .medium)).foregroundStyle(typography.secondary.opacity(appearance.translationOpacity)).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .modifier(MainLyricRowMotion(appearance: appearance,
                    duration: duration, reduced: reduced))
                .contentShape(.rect)
        }.buttonStyle(.plain).disabled(!live).accessibilityLabel(gap ? "间奏" : text)
            .accessibilityHint("跳转到 " + timeString(doc.seekPosition(for: doc.lines[range.lowerBound], globalOffsetMilliseconds: model.session.globalOffsetMilliseconds)))
    }
}

/// Fit one shared width into the available height, then center the cover,
/// metadata and transport together. Metadata and transport have fixed row
/// heights, including while both metadata transition views exist.
struct PlayerColumnLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: .init(width: 300, height: 560))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let fullWidth = ProposedViewSize(width: bounds.width, height: nil)
        let metadata = subviews[1].sizeThatFits(fullWidth)
        let transport = subviews[2].sizeThatFits(fullWidth)
        let width = max(0, min(bounds.width, bounds.height - metadata.height - transport.height - 38))
        let x = bounds.midX - width / 2
        let sharedWidth = ProposedViewSize(width: width, height: nil)
        subviews[0].place(at: .init(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: .init(width: width, height: width))
        subviews[1].place(at: .init(x: x, y: bounds.minY + width + 20),
                          anchor: .topLeading, proposal: sharedWidth)
        subviews[2].place(at: .init(x: x, y: bounds.maxY),
                          anchor: .bottomLeading, proposal: sharedWidth)
    }
}

/// Keep the progress width independent of the buttons' minimum width in a
/// short window. The existing button sizes can extend around the same center.
private struct PlayerTransportLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let width = proposal.width ?? 300
        let row = ProposedViewSize(width: width, height: nil)
        return .init(width: width,
            height: subviews[0].sizeThatFits(row).height + 12 + subviews[1].sizeThatFits(row).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let row = ProposedViewSize(width: bounds.width, height: nil)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: row)
        subviews[1].place(at: .init(x: bounds.midX, y: bounds.maxY), anchor: .bottom, proposal: row)
    }
}

struct TrackMetadata: View {
    let track: Track?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(track?.title ?? "还没有音乐在播放")
                    .font(.system(size: 24, weight: .bold)).lineLimit(2).minimumScaleFactor(0.84).textSelection(.enabled)
                Text(track?.artist.isEmpty == false ? track!.artist : "打开播放器并播放歌曲")
                    .font(.system(size: 15)).foregroundStyle(Color.primary.opacity(0.65)).lineLimit(1)
            }
            HStack(spacing: 5) {
                if let album = track?.album, !album.isEmpty {
                    Image(systemName: "music.note")
                    Text(album)
                }
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(Color.primary.opacity(0.66)).lineLimit(1)
                .frame(height: 14, alignment: .leading).padding(.top, 5)
        }.frame(height: 102, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CompactTrackMetadata: View {
    let track: Track?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(track?.title ?? "未在播放").font(.system(size: 16, weight: .semibold)).lineLimit(1)
            Text(track?.artist ?? "打开播放器并播放歌曲").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Observing visibility in this modifier avoids rebuilding every lyric row when
/// AppKit closes/minimizes the window. Only the active renderer needs to stop.
private struct MainLyricVisibility: ViewModifier {
    let model: AppModel
    let changed: (Bool) -> Void
    func body(content: Content) -> some View {
        content.onChange(of: model.mainWindowVisible, initial: true) { _, value in changed(value) }
    }
}
