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
