import Foundation
import SwiftUI

struct StableRelease: Equatable, Sendable {
    static let latest = URL(string: "https://github.com/wzk112/LyricsX-Next/releases/latest")!
    static let api = URL(string: "https://api.github.com/repos/wzk112/LyricsX-Next/releases/latest")!
    let version: String
    let page: URL

    init(page: URL) throws {
        let tag = page.lastPathComponent
        let canonical = Self.latest.deletingLastPathComponent().appendingPathComponent("tag").appendingPathComponent(tag)
        guard page == canonical, tag.wholeMatch(of: /v[0-9]+\.[0-9]+\.[0-9]+/) != nil else {
            throw URLError(.cannotParseResponse)
        }
        version = String(tag.dropFirst())
        self.page = page
    }

    func comparison(to installed: String) -> ComparisonResult {
        let base = installed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? installed
        let result = version.compare(base, options: .numeric)
        return result == .orderedSame && base != installed ? .orderedDescending : result
    }

    func summary(current: String) -> String {
        switch comparison(to: current) {
        case .orderedDescending: "发现新版本 \(version)，当前版本为 \(current)。"
        case .orderedSame: "已是最新版本 \(version)。"
        case .orderedAscending: "当前版本 \(current) 高于最新正式版 \(version)。"
        }
    }

    static func fetch(request: (URLRequest) async throws -> (Data, URLResponse) = {
        try await URLSession.shared.data(for: $0)
    }) async throws -> Self {
        let (data, response) = try await request(URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200:
            struct Release: Decodable { let tag_name: String; let html_url: URL }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let result = try StableRelease(page: release.html_url)
            guard release.tag_name == "v" + result.version else { throw URLError(.cannotParseResponse) }
            return result
        case 403, 429:
            // GitHub's public latest redirect remains available when the anonymous API quota is exhausted.
            var head = URLRequest(url: latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            head.httpMethod = "HEAD"
            let (_, redirect) = try await request(head)
            guard (redirect as? HTTPURLResponse)?.statusCode == 200, let url = redirect.url else {
                throw URLError(.badServerResponse)
            }
            return try StableRelease(page: url)
        default:
            throw URLError(.badServerResponse)
        }
    }
}

enum ReleaseCheck: Equatable {
    case idle, checking, success(StableRelease), failed

    var detail: String {
        switch self {
        case .idle: "手动检查 GitHub 上的最新正式版。"
        case .checking: "正在获取最新正式版…"
        case .success(let release): release.summary(current: GuideContent.displayVersion)
        case .failed: "无法获取版本信息，请检查网络后重试，或直接查看发布页。"
        }
    }
    var page: URL {
        if case .success(let release) = self { return release.page }
        return StableRelease.latest
    }
}

struct ReleaseCheckRow: View {
    let model: AppModel
    var body: some View {
        let status = model.releaseCheck
        SettingRow(title: "版本与下载", detail: status.detail) {
            HStack(spacing: 12) {
                if status == .checking { ProgressView().controlSize(.small) }
                Button("检查更新") { model.checkForUpdates(showAlert: false) }
                    .disabled(status == .checking)
                Link("查看发布页", destination: status.page)
            }
        }
    }
}
