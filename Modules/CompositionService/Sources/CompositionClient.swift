import Foundation
import ComposableArchitecture
import Models

/// AVFoundationCompositionService 를 TCA @DependencyClient 로 노출한 형태.
@DependencyClient
public struct CompositionClient: Sendable {
    public var export: @Sendable (
        _ clips: [Clip],
        _ rotations: [Clip.ID: ClipRotation],
        _ transforms: [Clip.ID: ClipTransform],
        _ clipLabels: [Clip.ID: ClipLabel],
        _ lyrics: FilmLyrics?,
        _ output: FilmVideoOutput
    ) -> AsyncStream<ExportEvent> = { _, _, _, _, _, _ in
        AsyncStream { $0.finish() }
    }

    public var firstFrame: @Sendable (
        _ clip: Clip,
        _ rotations: [Clip.ID: ClipRotation],
        _ transforms: [Clip.ID: ClipTransform],
        _ clipLabels: [Clip.ID: ClipLabel],
        _ lyrics: FilmLyrics?,
        _ aspect: FilmOutputAspect,
        _ grade: FilmGrade,
        _ stamp: FilmStamp
    ) async -> Data? = { _, _, _, _, _, _, _, _ in nil }
}

extension CompositionClient: DependencyKey {
    public static let liveValue: CompositionClient = {
        let service = AVFoundationCompositionService()
        return CompositionClient(
            export: { clips, rotations, transforms, clipLabels, lyrics, output in
                service.export(clips: clips, rotations: rotations, transforms: transforms, clipLabels: clipLabels,
                               lyrics: lyrics, output: output)
            },
            firstFrame: { clip, rotations, transforms, clipLabels, lyrics, aspect, grade, stamp in
                await service.firstFrame(clip: clip, rotations: rotations, transforms: transforms, clipLabels: clipLabels,
                                         lyrics: lyrics, aspect: aspect, grade: grade, stamp: stamp)
            }
        )
    }()

    public static let testValue = CompositionClient()
}

public extension DependencyValues {
    var compositionClient: CompositionClient {
        get { self[CompositionClient.self] }
        set { self[CompositionClient.self] = newValue }
    }
}

extension CompositionClient: FilmComposing {}

public extension CompositionClient {
    /// 미리보기를 사용하지 않는 테스트에서도 합성만 주입할 수 있게 한다.
    init(export: @escaping @Sendable ([Clip], [Clip.ID: ClipRotation], [Clip.ID: ClipTransform],
                                      [Clip.ID: ClipLabel], FilmLyrics?, FilmVideoOutput) -> AsyncStream<ExportEvent>) {
        self.init()
        self.export = export
    }
}
