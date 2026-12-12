import Foundation

public enum FilmExportEvent: Sendable {
    case progress(Double)
    case completed(URL)
    case failed(String)
}

/// 완성본에 자동으로 그리는 정보만 제어한다. 직접 쓴 자막과 가사는 별개다.
public enum FilmStamp: String, CaseIterable, Sendable {
    case dateAndTime, dateOnly, hidden
}

/// 영상 제작 시작 시 선택한 출력을 하나의 값으로 고정한다.
public struct FilmVideoOutput: Equatable, Sendable {
    public let resolution: FilmOutputResolution
    public let aspect: FilmOutputAspect
    public let grade: FilmGrade
    public let stamp: FilmStamp

    public init(resolution: FilmOutputResolution = .fullHD, aspect: FilmOutputAspect = .story,
                grade: FilmGrade = FilmGrade(), stamp: FilmStamp = .dateAndTime) {
        self.resolution = resolution
        self.aspect = aspect
        self.grade = grade
        self.stamp = stamp
    }
}

public protocol FilmComposing: Sendable {
    func export(clips: [Clip], rotations: [Clip.ID: ClipRotation],
                transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                lyrics: FilmLyrics?, output: FilmVideoOutput) -> AsyncStream<FilmExportEvent>

    func firstFrame(clip: Clip, rotations: [Clip.ID: ClipRotation],
                    transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                    lyrics: FilmLyrics?, aspect: FilmOutputAspect, grade: FilmGrade,
                    stamp: FilmStamp) async -> Data?
}

public extension FilmComposing {
    func firstFrame(clip: Clip, rotations: [Clip.ID: ClipRotation],
                    transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                    lyrics: FilmLyrics?, aspect: FilmOutputAspect, grade: FilmGrade,
                    stamp: FilmStamp) async -> Data? { nil }

    func firstFrame(clip: Clip, rotations: [Clip.ID: ClipRotation],
                    transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                    lyrics: FilmLyrics?, aspect: FilmOutputAspect, grade: FilmGrade = FilmGrade()) async -> Data? {
        await firstFrame(clip: clip, rotations: rotations, transforms: transforms, clipLabels: clipLabels,
                         lyrics: lyrics, aspect: aspect, grade: grade, stamp: .dateAndTime)
    }

    func export(clips: [Clip], rotations: [Clip.ID: ClipRotation],
                transforms: [Clip.ID: ClipTransform], clipLabels: [Clip.ID: ClipLabel],
                lyrics: FilmLyrics? = nil, resolution: FilmOutputResolution = .fullHD,
                aspect: FilmOutputAspect = .story) -> AsyncStream<FilmExportEvent> {
        export(clips: clips, rotations: rotations, transforms: transforms, clipLabels: clipLabels,
               lyrics: lyrics, output: FilmVideoOutput(resolution: resolution, aspect: aspect))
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
