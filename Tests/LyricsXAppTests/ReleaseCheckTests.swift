import Foundation
import Testing
@testable import LyricsXApp

struct ReleaseCheckTests {
    private let page = URL(string: "https://github.com/wzk112/LyricsX-Next/releases/tag/v2.1.10")!

    @Test func numericComparisonAndStableTags() throws {
        let release = try StableRelease(page: page)
        #expect(release.comparison(to: "2.1.9") == .orderedDescending)
        #expect(release.comparison(to: "2.1.10-preview.2") == .orderedDescending)
        #expect(release.comparison(to: "2.1.10") == .orderedSame)
        #expect(release.comparison(to: "2.2.0") == .orderedAscending)
        for invalid in ["https://example.org/releases/tag/v2.1.10", page.absoluteString + "-preview.1",
                        "https://github.com/other/project/releases/tag/v2.1.10", page.absoluteString + "?extra"] {
            #expect(throws: URLError.self) { try StableRelease(page: URL(string: invalid)!) }
        }
    }

    @Test func validatesReleaseMetadata() async throws {
        let response = HTTPURLResponse(url: StableRelease.api, statusCode: 200, httpVersion: nil, headerFields: nil)!
        func fetch(_ tag: String) async throws -> StableRelease {
            try await StableRelease.fetch { request in
                #expect(request.url == StableRelease.api)
                return (Data(#"{"tag_name":"\#(tag)","html_url":"\#(page.absoluteString)"}"#.utf8), response)
            }
        }
        let result = try await fetch("v2.1.10")
        #expect(result.page == page && result.version == "2.1.10")
        await #expect(throws: URLError.self) { try await fetch("v2.1.1") }
    }

    @Test(arguments: [403, 429])
    func rateLimitedAPIUsesLatestRedirect(_ status: Int) async throws {
        let result = try await StableRelease.fetch { request in
            let fallback = request.url == StableRelease.latest
            #expect(request.httpMethod == (fallback ? "HEAD" : "GET"))
            return (Data(), HTTPURLResponse(url: fallback ? page : StableRelease.api,
                statusCode: fallback ? 200 : status, httpVersion: nil, headerFields: nil)!)
        }
        #expect(result.page == page)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LYRICSX_UPDATE_QA"] != nil))
    func liveStableDiscovery() async throws {
        let release = try await StableRelease.fetch()
        print("Latest stable", release.version, release.page.absoluteString)
        #expect(release.version == ProcessInfo.processInfo.environment["LYRICSX_UPDATE_QA"])
    }
}
