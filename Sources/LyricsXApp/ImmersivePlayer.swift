import SwiftUI
import LyricsXCore

struct ImmersivePlayer: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var controlsVisible = true
    @State private var lastMovement = Date.now
    @State private var interacting = false

    private var motion: Bool { !reduced && !model.preferences.reduceMotion }
    private var style: StageStyle { model.preferences.stageStyle }

    private var hasLyrics: Bool {
        guard let doc = model.session.document else { return false }
        return !model.session.documentIsPlaceholder && !doc.isInstrumental
    }
    private var stageEffects: LyricEmphasisOptions {
        var effects = model.preferences.lyricEmphasis
        effects.stage = true
        effects.compactHalo = true
        return effects
    }
    private var stageInk: LyricWordColors? {
        let p = model.preferences
        if p.followArtworkColors || p.separateWordColors || p.lyricPrimaryColor != "FFFFFF" {
            return p.mainTypography(colorScheme: .dark).adaptedForGlass(dark: true).wordColors
        }
        if p.stageFollowsCover, let theme = p.artworkTheme, !theme.palette.isEmpty {
            return LyricWordColors(sung: .white, unsung: LyricTypography.color(theme.sung).opacity(0.64),
                                   plain: .white, glow: LyricGlowInk(hex: theme.secondary))
        }
        let hue = switch style {
        case .aurora: "FFD7BF"
        case .orbit: "AEE6FF"
        case .tide: "9BFFEE"
        }
        return LyricWordColors(sung: .white, unsung: LyricTypography.color(hue).opacity(0.59),
                               plain: .white, glow: LyricGlowInk(hex: hue))
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let split = style == .orbit && size.width > 800
            let side = min(size.width * 0.30, size.height * 0.48)
            let textWidth = size.width * (split ? 0.46 : 0.85)
            ZStack {
                ZStack {
                    if split {
                        album(side: side, metadata: false)
                            .position(x: size.width * 0.30, y: size.height / 2)
                    }
                    ZStack {
                        stage(width: textWidth, height: size.height, split: split)
                    }
                    .frame(width: textWidth, height: size.height * 0.70)
                    .position(x: size.width * (split ? 0.72 : 0.5), y: size.height / 2)
                    .animation(motion ? .timingCurve(0.22, 0.65, 0.25, 1, duration: 0.34) : nil, value: model.overlayPresentationMode)
                    .animation(motion ? .easeInOut(duration: 0.36) : nil, value: model.session.document?.id)
                }
                .id(style)
                .transition(.opacity)
                .animation(motion ? .easeInOut(duration: 0.46) : nil, value: style)
                VStack(spacing: 0) {
                    HStack(spacing: 13) {
                        if hasLyrics {
                            if !split {
                                CoverArtwork(artwork: model.artwork, animated: motion).frame(width: 48, height: 48)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.session.track?.title ?? "LyricsX Next").font(.headline)
                                Text(model.session.track?.artist ?? "等待播放").font(.subheadline).opacity(0.64)
                            }.lineLimit(1)
                        }
                        Spacer()
                        if controlsVisible || !model.session.isPlaying {
                            Button { model.toggleStage?() } label: {
                                Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 32, height: 32)
                            }.buttonStyle(.plain).background(.black.opacity(0.24), in: .circle).foregroundStyle(.white).help("退出沉浸全屏  Esc").accessibilityLabel("退出沉浸全屏")
                        }
                    }
                    Spacer()
                    if controlsVisible || !model.session.isPlaying {
                        controls.onHover { interacting = $0; reveal() }
                    }
                }.padding(.horizontal, 36).padding(.vertical, 28)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in if case .active = phase { reveal() } }
            .onTapGesture { reveal() }
            .animation(motion ? .easeInOut(duration: 0.25) : nil, value: controlsVisible)
            .task(id: lastMovement) {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                if !interacting { controlsVisible = false }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onExitCommand { model.toggleStage?() }
    }
    private func reveal() {
        if !controlsVisible { controlsVisible = true }
        if Date.now.timeIntervalSince(lastMovement) > 0.2 { lastMovement = .now }
    }

    private var controls: some View {
        @Bindable var prefs = model.preferences
        return ViewThatFits {
            HStack(spacing: 18) {
                transport
                Divider().frame(height: 20)
                Picker("全屏风格", selection: $prefs.stageStyle) {
                    ForEach(StageStyle.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 195)
                options
            }
            HStack { transport; options }
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
        .background(.black.opacity(0.22), in: .capsule)
        .glassEffect(.regular, in: .capsule)
    }

    private var options: some View {
        @Bindable var p = model.preferences
        return Menu {
            Picker("风格", selection: $p.stageStyle) {
                ForEach(StageStyle.allCases) { Text($0.title).tag($0) }
            }
            Toggle("全屏配色跟随封面", isOn: $p.stageFollowsCover)
            Toggle("显示罗马音", isOn: $p.showRomanization)
            Toggle("显示翻译", isOn: $p.showTranslation)
            Toggle("前奏与间奏倒计时", isOn: $p.showCountdown)
            Toggle("节奏联动（需要系统音频录制权限）", isOn: $p.musicReactive)
            if p.musicReactive && !model.rhythmStatus.isEmpty {
                Text(model.rhythmStatus)
                Button("重试音频连接") { model.rhythmRetry &+= 1 }
            }
            Button("退出沉浸全屏") { model.toggleStage?() }
        } label: { Image(systemName: "slider.horizontal.3") }
        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("全屏选项")
    }
    private var transport: some View {
        HStack(spacing: 22) {
            Button { model.skip(next: false) } label: { Image(systemName: "backward.fill") }.accessibilityLabel("上一首")
            Button { model.playPause() } label: {
                Image(systemName: model.session.isPlaying ? "pause.fill" : "play.fill").frame(width: 24)
            }.accessibilityLabel(model.session.isPlaying ? "暂停" : "播放")
            Button { model.skip(next: true) } label: { Image(systemName: "forward.fill") }.accessibilityLabel("下一首")
        }.font(.system(size: 19)).buttonStyle(.plain).disabled(model.session.track == nil)
    }

    @ViewBuilder private func stage(width: CGFloat, height: CGFloat, split: Bool) -> some View {
        if hasLyrics, let doc = model.session.document {
            if doc.isSynced {
                let cue = model.preferences.showCountdown ? model.session.countdown : nil
                let index = model.session.currentLineIndex
                if let cue {
                    VStack(spacing: 22) {
                        Text(cue.kind.rawValue).font(.title2).tracking(6).opacity(0.72)
                        Text(String(cue.seconds)).font(.system(size: min(height * 0.17, 128), weight: .light, design: .rounded))
                            .monospacedDigit().contentTransition(motion ? .numericText(countsDown: true) : .identity)
                            .animation(motion ? .easeOut(duration: 0.25) : nil, value: cue.seconds)
                        preview(doc, cue.nextIndex, width: width)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else if let index, doc.lines.indices.contains(index), model.overlayPresentationMode == .lyrics {
                    let plan = LyricLinePresentation.incremental(lines: doc.lines, index: index, transform: model.preferences.text)
                    ZStack {
                        if let plan {
                            verse(doc, index: index, active: true, width: width, height: height, arrival: plan)
                                .transition(.opacity)
                        } else {
                            StageVerseRail(lines: doc.lines, index: index, style: style, reduced: !motion) { i, active, pose in
                                verse(doc, index: i, active: active, width: width, height: height, pose: pose)
                            }
                            .id(doc.id)
                            .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                    }
                    .animation(motion ? .easeOut(duration: 0.12) : nil, value: plan != nil)
                } else {
                    VStack(spacing: 22) {
                        Text("•••").font(.largeTitle).tracking(6)
                        preview(doc, (index ?? -1) + 1, width: width)
                    }
                }
            } else {
                ScrollView {
                    Text(model.preferences.text(doc.plainText ?? "")).font(.system(size: min(36, width * 0.045), weight: .medium))
                        .lineSpacing(15).textSelection(.enabled).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.vertical, 44)
                }.id(doc.id).mask(LinearGradient(colors: [.clear,.black,.black,.black,.black,.black,.clear],
                                             startPoint: .top, endPoint: .bottom))
            }
        } else {
            album(side: min(width * 0.46, height * 0.39), metadata: true, showArt: !split)
        }
    }
    func album(side: CGFloat, metadata: Bool, showArt: Bool = true) -> some View {
        VStack(spacing: 16) {
            if showArt {
                CoverArtwork(artwork: model.artwork, animated: motion, loading: model.artworkLoading, managedHandover: true)
                    .frame(width: side, height: side).shadow(color: .black.opacity(0.35), radius: 26, y: 14)
            }
            if metadata {
                Text(model.session.track?.title ?? "等待播放").font(.system(size: 36, weight: .bold))
                    .lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                Text(model.session.track?.artist ?? "打开播放器，播放一首歌").font(.title3).opacity(0.7).lineLimit(2)
                if model.session.isSearching { ProgressView().controlSize(.small) }
            }
        }
    }
    func verse(_ doc: LyricsDocument, index: Int, active: Bool, width: CGFloat, height: CGFloat, arrival: LyricLinePresentation? = nil, pose: StagePose = .init()) -> some View {
        let p = model.preferences
        let line = doc.lines[index]
        let scale = style == .tide ? 0.86 : 1.0
        let subtitles = p.lyricSubtitles(line)
        let density = line.text.count + (arrival?.layoutTail.count ?? 0) > 28 || (subtitles.reading != nil && subtitles.translation != nil)
        let font = min(96, height * (density ? 0.081 : 0.106), width * 0.082) * scale
        return VStack(spacing: max(10, height * 0.021)) {
            Button { model.seek(doc.seekPosition(for: line, globalOffsetMilliseconds: model.session.globalOffsetMilliseconds)) } label: {
                LiveLyricText(session: model.session, line: line, document: doc, active: active,
                              rendering: { model.mainWindowVisible && model.immersive }, text: p.text(line.text), effects: stageEffects, arrival: arrival)
                    .font(p.typography.font(size: font, weight: .bold)).lineLimit(3).minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(!active && line.hasWordTiming && index > (model.session.currentLineIndex ?? -1)
                        ? stageInk?.unsung ?? .white : .white)
                    .environment(\.lyricWordColors, stageInk)
            }.buttonStyle(.plain)
            .alignmentGuide(.stagePrimaryBottom) { $0.height }
            if let reading = subtitles.reading {
                Text(reading).font(.system(size: font * 0.43, weight: .medium, design: .rounded))
                    .opacity(0.88 * pose.reading).offset(y: (1 - pose.reading) * 6)
                    .accessibilityHidden(!active).lineLimit(2).minimumScaleFactor(0.6)
            }
            if let translation = subtitles.translation {
                Text(translation).font(p.typography.font(size: font * 0.42, weight: .medium))
                    .opacity(0.74 * pose.translation).offset(y: (1 - pose.translation) * 9)
                    .accessibilityHidden(!active).lineLimit(2).minimumScaleFactor(0.55)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: width)
    }
    @ViewBuilder private func preview(_ doc: LyricsDocument, _ index: Int, width: CGFloat) -> some View {
        if doc.lines.indices.contains(index),
           let line = doc.lines[index...].first(where: { !AppModel.isLyricGap($0.text) }) {
            Button { model.seek(doc.seekPosition(for: line, globalOffsetMilliseconds: model.session.globalOffsetMilliseconds)) } label: {
                Text(model.preferences.text(line.text)).font(.system(size: min(32, width * 0.035), weight: .medium))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5).opacity(0.54)
            }.buttonStyle(.plain)
        }
    }
}
