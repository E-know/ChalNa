import AVFoundation
import Foundation
import Models

/// 움직이는 연작의 영상 2~3개를 한 번의 변경 요청으로 순서대로 저장한다.
enum VideoBatchWriter {
    struct Video: Sendable, Equatable {
        let filename: String
        let url: URL
    }

    /// 권한을 요청하기 전에 모든 파일을 검사한다. 크기가 섞이거나 영상이 아닌 파일이 있으면 저장하지 않는다.
    static func save(
        _ urls: [URL],
        hasAccess: @Sendable () async -> Bool,
        commit: @Sendable ([Video]) async throws -> Void
    ) async -> FilmPhotoBatchResult {
        guard (2...3).contains(urls.count) else { return .failed }
        var batch: [Video] = []
        var height: Int?
        for (index, url) in urls.enumerated() {
            guard !Task.isCancelled, let pixels = await videoHeight(url),
                  height == nil || height == pixels else { return .failed }
            height = pixels
            batch.append(Video(filename: "ChalNa-0\(index + 1).mp4", url: url))
        }
        guard !Task.isCancelled else { return .failed }
        guard await hasAccess() else { return .denied }
        guard !Task.isCancelled else { return .failed }
        do {
            try await commit(batch)
            return .saved
        } catch {
            return .failed
        }
    }

    /// 1080 폭 세로 인화 영상의 높이. 영상 트랙이 정확히 하나이고 회전이 없어야 한다.
    static func videoHeight(_ url: URL) async -> Int? {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), tracks.count == 1,
              let size = try? await tracks[0].load(.naturalSize),
              let transform = try? await tracks[0].load(.preferredTransform), transform.isIdentity,
              let duration = try? await asset.load(.duration), duration.seconds > 0 else { return nil }
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width == 1080, height == 1920 || height == 1350 else { return nil }
        return height
    }
}
