import ComposableArchitecture
import Foundation
import Models
import Testing
@testable import TimelineFeature

struct LyricsClientTests {
    @Test func searchesByKeywordAndKeepsOnlySyncedTracks() async throws {
        let query = "가수 A+B & 50% #1"
        let search = LRCLIBSearch(dataForRequest: { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "GET")
            #expect(url.scheme == "https" && url.host == "lrclib.net" && url.path == "/api/search")
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            #expect(components.queryItems == [URLQueryItem(name: "q", value: query)])
            #expect(components.percentEncodedQuery?.contains("%2B") == true)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "ChalNa v\(version) (https://github.com/E-know/ChalNa)")
            return try Self.response(request, body: """
            [
              {"id":1,"trackName":"곡","artistName":"가수","albumName":"앨범","duration":12.5,"instrumental":false,"syncedLyrics":"[00:01.20] 가사"},
              {"id":2,"trackName":"곡","artistName":"가수","albumName":"","duration":12,"instrumental":true,"syncedLyrics":"[00:01.20] ♪"},
              {"id":3,"trackName":"곡","artistName":"가수","albumName":"","duration":12,"instrumental":false,"syncedLyrics":null,"plainLyrics":"가사"},
              {"id":4,"trackName":"곡","artistName":"가수","albumName":"","duration":12,"instrumental":false,"syncedLyrics":"가사"}
            ]
            """)
        })
        let tracks = try await search.search("  \(query)  ")
        let expected = try #require(LyricsTrack(id: 1, title: "곡", artist: "가수", album: "앨범",
                                               duration: 12.5, syncedLyrics: "[00:01.20] 가사"))
        #expect(tracks == [expected])
    }

    @Test func emptyQuerySkipsNetworkAndSubsequentSearchesAreSpaced() async throws {
        let now = LockIsolated(ContinuousClock().now)
        let calls = LockIsolated(0)
        let search = LRCLIBSearch(now: { now.value }) { request in
            calls.withValue { $0 += 1 }
            return try Self.response(request)
        }
        _ = try await search.search(" \n")
        #expect(calls.value == 0)
        let tracks = try await search.search("first")
        #expect(tracks.isEmpty)
        now.withValue { $0 += .milliseconds(199) }
        await #expect(throws: LyricsClientError.rateLimited) { try await search.search("too soon") }
        #expect(calls.value == 1)
        now.withValue { $0 += .milliseconds(301) }
        _ = try await search.search("second")
        #expect(calls.value == 2)
    }

    @Test(arguments: [429, 503])
    func honorsRetryAfterEvenWithNonJSONBody(status: Int) async throws {
        let now = LockIsolated(ContinuousClock().now)
        let calls = LockIsolated(0)
        let search = LRCLIBSearch(now: { now.value }) { request in
            calls.withValue { $0 += 1 }
            if calls.value == 1 {
                return try Self.response(request, status: status, type: "text/plain", retry: "10", body: "busy")
            }
            return try Self.response(request)
        }
        await #expect(throws: LyricsClientError.rateLimited) { try await search.search("first") }
        now.withValue { $0 += .seconds(9) }
        await #expect(throws: LyricsClientError.rateLimited) { try await search.search("too soon") }
        #expect(calls.value == 1)
        now.withValue { $0 += .seconds(5) }
        _ = try await search.search("second")
        #expect(calls.value == 2)
    }

    @Test func rejectsHTTPAndBodyErrors() async {
        for (status, type) in [(500, "application/json"), (200, "text/plain")] {
            let search = LRCLIBSearch(dataForRequest: { request in
                try Self.response(request, status: status, type: type)
            })
            await #expect(throws: LyricsClientError.invalidResponse) { try await search.search("query") }
        }
        let malformed = LRCLIBSearch(dataForRequest: { try Self.response($0, body: "{}") })
        await #expect(throws: DecodingError.self) { try await malformed.search("query") }
    }

    @Test func blocksConcurrentSearchAndDiscardsLateResponseAfterCancellation() async {
        let started = AsyncStream<Void>.makeStream()
        let pending = AsyncStream<Void>.makeStream()
        let search = LRCLIBSearch(dataForRequest: { request in
            started.continuation.finish()
            for await _ in pending.stream {}
            return try Self.response(request)
        })
        let task = Task { try await search.search("query") }
        for await _ in started.stream {}
        await #expect(throws: LyricsClientError.rateLimited) { try await search.search("another") }
        task.cancel()
        pending.continuation.finish()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private static func response(
        _ request: URLRequest, status: Int = 200, type: String = "application/json; charset=utf-8",
        retry: String? = nil, body: String = "[]"
    ) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        var headers = ["Content-Type": type]
        headers["Retry-After"] = retry
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
        return (Data(body.utf8), response)
    }
}
