import ComposableArchitecture
import Foundation
import Models

@DependencyClient
public struct LyricsClient: Sendable {
    public var search: @Sendable (String) async throws -> [LyricsTrack]
}

extension LyricsClient: DependencyKey {
    public static let liveValue = Self(search: { [client = LRCLIBSearch()] query in
        try await client.search(query)
    })
    public static let testValue = Self()
}

public extension DependencyValues {
    var lyricsClient: LyricsClient {
        get { self[LyricsClient.self] }
        set { self[LyricsClient.self] = newValue }
    }
}

enum LyricsClientError: Error, Equatable {
    case rateLimited
    case invalidResponse
}

actor LRCLIBSearch {
    private let now: @Sendable () -> ContinuousClock.Instant
    private let dataForRequest: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private var inFlight = false
    private var nextRequest: ContinuousClock.Instant?

    init(
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        dataForRequest: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await URLSession.shared.data(for: $0)
        }
    ) {
        self.now = now
        self.dataForRequest = dataForRequest
    }

    func search(_ query: String) async throws -> [LyricsTrack] {
        try Task.checkCancellation()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        guard !inFlight else { throw LyricsClientError.rateLimited }
        if let nextRequest, now() < nextRequest { throw LyricsClientError.rateLimited }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "lrclib.net"
        components.path = "/api/search"
        components.queryItems = [URLQueryItem(name: "q", value: term)]
        // 서버는 쿼리의 인코딩되지 않은 +를 공백으로 읽는다.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        request.setValue("ChalNa v\(version) (https://github.com/E-know/ChalNa)", forHTTPHeaderField: "User-Agent")

        inFlight = true
        var delay = Duration.milliseconds(300)
        defer {
            inFlight = false
            nextRequest = now() + delay
        }
        let (data, response) = try await dataForRequest(request)
        guard let http = response as? HTTPURLResponse else { throw LyricsClientError.invalidResponse }
        if http.statusCode == 429 || http.statusCode == 503 {
            let seconds = UInt32(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 1
            delay = .seconds(Double(max(1, seconds)) * Double.random(in: 1...1.3))
            throw LyricsClientError.rateLimited
        }
        try Task.checkCancellation()
        guard (200..<300).contains(http.statusCode), http.mimeType == "application/json" else {
            throw LyricsClientError.invalidResponse
        }
        return try JSONDecoder().decode([Record].self, from: data).compactMap { record in
            guard !record.instrumental, let lyrics = record.syncedLyrics else { return nil }
            return LyricsTrack(id: record.id, title: record.trackName, artist: record.artistName,
                               album: record.albumName, duration: record.duration, syncedLyrics: lyrics)
        }
    }

    private struct Record: Decodable {
        let id: Int
        let trackName: String
        let artistName: String
        let albumName: String
        let duration: TimeInterval
        let instrumental: Bool
        let syncedLyrics: String?
    }
}
