import Foundation

public enum FilmExportEvent: Sendable {
    case progress(Double)
    case completed(URL)
    case failed(String)
}

public protocol FilmComposing: Sendable {
    func export(
        clips: [Clip],
        rotations: [Clip.ID: ClipRotation],
        transforms: [Clip.ID: ClipTransform],
        clipLabels: [Clip.ID: ClipLabel],
        lyrics: FilmLyrics?,
        resolution: FilmOutputResolution,
        aspect: FilmOutputAspect
    ) -> AsyncStream<FilmExportEvent>

    func firstFrame(clip: Clip, rotations: [Clip.ID: ClipRotation],
                    transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                    lyrics: FilmLyrics?, aspect: FilmOutputAspect) async -> Data?
}

public extension FilmComposing {
    func firstFrame(clip: Clip, rotations: [Clip.ID: ClipRotation],
                    transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                    lyrics: FilmLyrics?, aspect: FilmOutputAspect) async -> Data? { nil }

    func export(clips: [Clip], rotations: [Clip.ID: ClipRotation],
                transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                lyrics: FilmLyrics?, resolution: FilmOutputResolution) -> AsyncStream<FilmExportEvent> {
        export(clips: clips, rotations: rotations, transforms: transforms, clipLabels: clipLabels,
               lyrics: lyrics, resolution: resolution, aspect: .story)
    }

    func export(
        clips: [Clip],
        rotations: [Clip.ID: ClipRotation],
        transforms: [Clip.ID: ClipTransform],
        clipLabels: [Clip.ID: ClipLabel],
        resolution: FilmOutputResolution = .fullHD
    ) -> AsyncStream<FilmExportEvent> {
        export(clips: clips, rotations: rotations, transforms: transforms, clipLabels: clipLabels,
               lyrics: nil, resolution: resolution, aspect: .story)
    }
}

public enum FilmPhotoSaveResult: Equatable, Sendable {
    case ok(localIdentifier: String)
    case denied
    case failed(String)
}

public enum PhotoVideoAvailability: Equatable, Sendable {
    case available
    case missing
    case authorizationRequired
    case accessRequired
}

public protocol FilmPhotoWriting: Sendable {
    func saveVideo(at url: URL) async -> FilmPhotoSaveResult
}
