import ComposableArchitecture
import Foundation
import Models

private enum StillWriterKey: TestDependencyKey {
    static let testValue: @Sendable (Data) async -> FilmPhotoSaveResult = { _ in .denied }
}

public extension DependencyValues {
    var stillWriter: @Sendable (Data) async -> FilmPhotoSaveResult {
        get { self[StillWriterKey.self] }
        set { self[StillWriterKey.self] = newValue }
    }
}

private enum SeriesWriterKey: TestDependencyKey {
    static let testValue: @Sendable ([Data]) async -> FilmPhotoBatchResult = { _ in .denied }
}

public extension DependencyValues {
    var seriesWriter: @Sendable ([Data]) async -> FilmPhotoBatchResult {
        get { self[SeriesWriterKey.self] }
        set { self[SeriesWriterKey.self] = newValue }
    }
}
