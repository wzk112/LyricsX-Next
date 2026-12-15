import SwiftUI
import LyricsXCore
import LyricsXServices

enum VersionFilter: String, CaseIterable {
    case all = "全部", word = "逐字", translated = "双语", readings = "自带读音"

    func includes(_ doc: LyricsDocument) -> Bool {
        switch self {
        case .all: true
        case .word: doc.hasWordTiming
        case .translated: doc.hasTranslation
        case .readings: doc.lines.contains { line in
            !line.attachments.isEmpty && ["ttml-romanization", "roma", "ro", "fu"].contains {
                line.attachments[$0]?.isEmpty == false
            }
        }
        }
    }
}

struct SearchView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var controller: LyricsSearchController
    @State private var filter = VersionFilter.all

    init(model: AppModel, controller: LyricsSearchController? = nil) {
        self.model = model
        _controller = State(initialValue: controller ?? LyricsSearchController(model: model))
    }
    var body: some View {
        @Bindable var search = controller
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                CoverArtwork(artwork: model.artwork, animated: false).frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("搜索歌词").font(.title2.bold())
                    Text(model.session.track.map { [$0.title, $0.artist].filter { !$0.isEmpty }.joined(separator: " · ") }
                         ?? "输入歌名或歌手查找歌词").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { model.importLyrics() } label: { Label("导入本地歌词", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderless)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.bordered)
            }
            HStack(spacing: 12) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("歌曲名和歌手", text: $search.query).textFieldStyle(.plain).onSubmit { controller.search() }
                    if !controller.query.isEmpty {
                        Button { controller.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除搜索词")
                    }
                }.padding(.horizontal, 14).frame(height: 36).background(.primary.opacity(0.06), in: .capsule)
                Toggle("完整搜索", isOn: $search.completeSearch).toggleStyle(.switch).controlSize(.small)
                    .help("打开后搜索更多别名和版本。关闭时精简重复版本，每个来源最多显示 12 个。")
                    .onChange(of: controller.completeSearch) { _, _ in controller.search() }
                Button("搜索", action: controller.search).buttonStyle(SearchActionStyle())
                    .disabled(controller.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            sourceBar
            HStack(alignment: .top, spacing: 20) {
                versions
                VStack(spacing: 12) {
                    SearchLyricPreview(model: model, document: controller.previewCandidate?.document ?? model.session.document,
                        isPreview: controller.previewCandidate != nil)
                    HStack(spacing: 8) {
                        if controller.previewCandidate != nil && !controller.previewIsApplied {
                            Button("看当前歌词") { controller.clearPreview() }.buttonStyle(.borderless)
                        } else {
                            Text(controller.previewIsApplied ? "当前使用中" : "点选左侧版本预览").font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(controller.previewIsApplied ? "已应用" : "应用当前歌词", action: controller.applyPreview)
                            .buttonStyle(SearchActionStyle()).disabled(!controller.canApplyPreview)
                    }
                    if let issue = model.session.persistenceError { Text(issue).font(.caption).foregroundStyle(.orange) }
                }.frame(width: 372)
            }
        }.padding(24).frame(width: 900, height: 620)
            .onAppear { controller.open() }
            .onDisappear { controller.cancel() }
            .onChange(of: model.session.trackRevision) { _, _ in filter = .all; controller.trackChanged() }
            .onChange(of: model.preferences.sourceSelectionKey) { _, _ in controller.search() }
    }

    private var sourceBar: some View {
        HStack(spacing: 12) {
            if controller.searching { ProgressView().controlSize(.small) }
            if let error = controller.error {
                Text(error).foregroundStyle(.orange).lineLimit(1).help(error)
            } else if controller.retainedPreviousResults {
                Text("正在更新，暂时保留上次结果")
            } else if controller.sourceStatuses.isEmpty {
                Text(controller.searching ? "正在查找可用版本…" : "找到 \(controller.results.count) 个版本")
            }
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    ForEach(controller.sourceStatuses) { status in
                        HStack(spacing: 5) {
                            if let issue = status.issue {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text(status.source + " · " + issue).lineLimit(1).frame(maxWidth: 260).help(issue)
                            } else {
                                Circle().fill(status.isSearching ? Color.accentColor : status.count > 0 ? .green : .secondary)
                                    .frame(width: 6, height: 6)
                                Text(status.source + "  " + (status.isSearching && status.count == 0 ? "…" : String(status.count)))
                            }
                        }
                    }
                }
            }.scrollIndicators(.hidden)
        }.font(.caption).foregroundStyle(.secondary).frame(height: 18)
    }

    private var versions: some View {
        let candidates = controller.results.filter { filter.includes($0.document) }
        return VStack(spacing: 10) {
            HStack {
                Text("版本").font(.headline)
                Text(String(candidates.count)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Picker("筛选版本", selection: $filter) {
                    ForEach(VersionFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 270)
            }
            if candidates.isEmpty {
                if controller.searching {
                    ContentUnavailableView("正在加载歌词", systemImage: "text.magnifyingglass")
                } else if !controller.results.isEmpty {
                    ContentUnavailableView {
                        Label("没有符合条件的版本", systemImage: "line.3.horizontal.decrease.circle")
                    } actions: { Button("显示全部") { filter = .all } }
                } else {
                    ContentUnavailableView("暂无结果", systemImage: "text.magnifyingglass",
                                           description: Text("试试只搜歌名，或导入本地歌词。"))
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(candidates) { candidate in
                            let applied = model.session.document?.representsSameVersion(as: candidate.document) == true
                            let selected = controller.previewCandidate?.id == candidate.id
                            Button { controller.preview(candidate) } label: {
                                VersionRow(doc: candidate.document, applied: applied, selected: selected)
                            }
                            .disabled(controller.retainedPreviousResults)
                            .buttonStyle(.plain).accessibilityHint("预览这个版本，不更换当前歌词")
                        }
                    }.padding(.trailing, 5)
                }.id(filter)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: filter) { _, new in
            if let selected = controller.previewCandidate, !new.includes(selected.document) { controller.clearPreview() }
        }
    }
}

private struct SearchActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold))
            .foregroundStyle(scheme == .dark ? Color.black : .white)
            .padding(.horizontal, 19).frame(height: 34)
            .background(scheme == .dark ? Color(white: 0.94) : Color(white: 0.12), in: .capsule)
            .opacity(enabled ? configuration.isPressed ? 0.65 : 1 : 0.35)
            .contentShape(.capsule)
    }
}

private struct VersionRow: View {
    @Environment(\.colorScheme) private var scheme
    let doc: LyricsDocument
    let applied, selected: Bool
    @State private var hovered = false

    private var highlight: Color { scheme == .dark ? Color(red: 0.62, green: 0.77, blue: 1) : Color(red: 0.16, green: 0.34, blue: 0.68) }
    private var source: String {
        if doc.source == AppleMusicLyricsSource.name { return "Apple Music 内嵌" }
        if AppleMusicCloudLyricsSource.isCloudSource(doc.source) { return "Apple Music 云端" }
        return doc.source
    }
    var body: some View {
        let timing = doc.isInstrumental ? "纯音乐" : doc.hasWordTiming ? "逐字" : doc.isSynced ? "逐行" : "纯文本"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(doc.title.isEmpty ? "未命名歌词" : doc.title).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                if applied {
                    Label("已应用", systemImage: "checkmark.circle.fill").foregroundStyle(highlight).font(.caption)
                }
                Image(systemName: selected ? "eye.fill" : "chevron.right").font(.caption)
                    .foregroundStyle(selected ? highlight : .secondary)
            }
            HStack(spacing: 6) {
                Text([doc.artist, source, doc.isSynced ? "\(doc.lines.count) 行" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .lineLimit(1).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                tag(timing, emphasized: doc.hasWordTiming)
                if doc.hasTranslation { tag("双语") }
                if VersionFilter.readings.includes(doc) { tag("读音") }
            }.font(.caption)
            if let first = doc.lines.first(where: { !$0.text.isEmpty })?.text
                ?? doc.plainText?.split(separator: "\n").first.map(String.init) {
                Text(first).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }.padding(.horizontal, 15).padding(.vertical, 12)
            .background(selected ? highlight.opacity(0.12) : Color.primary.opacity(hovered ? 0.08 : 0.038),
                        in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(highlight.opacity(selected ? 0.52 : 0)) }
            .contentShape(.rect).onHover { hovered = $0 }
            .help([doc.artist, source, doc.isSynced ? "\(doc.lines.count) 行" : timing].joined(separator: " · "))
    }
    private func tag(_ text: String, emphasized: Bool = false) -> some View {
        Text(text).font(.caption2.weight(.medium)).fixedSize()
            .foregroundStyle(emphasized ? highlight : .secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background((emphasized ? highlight : .primary).opacity(emphasized ? 0.11 : 0.065), in: .capsule)
    }
}

struct LibraryView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: LyricsCache.Entry?
    private var filtered: [LyricsCache.Entry] { model.library.filter { query.isEmpty || ($0.track.title + $0.track.artist).localizedCaseInsensitiveContains(query) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Text("歌词资料库").font(.title2.bold()); Text("\(model.library.count) 首").foregroundStyle(.secondary); if model.libraryLoading { ProgressView().controlSize(.small) }; Spacer(); Button("完成") { dismiss() } }
            TextField("搜索已保存的歌曲", text: $query).textFieldStyle(.roundedBorder)
            HSplitView {
                List(filtered) { entry in
                    Button { selected = entry } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.track.title).font(.headline)
                            Text(entry.track.artist + " · " + entry.url.pathExtension.uppercased()).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                    }.buttonStyle(.plain)
                }.frame(minWidth: 240).listStyle(.plain)
                ScrollView {
                    if let selected {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(selected.track.title).font(.title2.bold())
                            Text(LyricsCodec.export(selected.document, plain: true)).font(.system(size: 15)).lineSpacing(8).textSelection(.enabled)
                            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([selected.url]) }
                            if model.session.track != nil { Button("用于当前歌曲") { model.applyLyrics(selected.document, forTrackID: model.session.track?.id); dismiss() }.buttonStyle(.glass) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    } else { ContentUnavailableView("选择一首歌曲", systemImage: "text.book.closed", description: Text("这里直接显示现有缓存文件夹中的歌词。")) }
                }.frame(minWidth: 310)
            }
            HStack { Image(systemName: "folder"); Text(model.preferences.directory.path).lineLimit(1).truncationMode(.middle); Spacer(); Button("更改…") { model.chooseCacheDirectory() } }.font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(width: 740, height: 510).task { model.loadLibrary() }
            .onDisappear { selected = nil; model.unloadLibrary() }
    }
}
