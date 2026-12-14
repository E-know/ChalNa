import ComposableArchitecture
import Foundation
import Models
import PhotosUI
import SwiftUI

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

private enum VideoWriterKey: TestDependencyKey {
    static let testValue: @Sendable (URL) async -> FilmPhotoSaveResult = { _ in .denied }
}

private enum VideosWriterKey: TestDependencyKey {
    static let testValue: @Sendable ([URL]) async -> FilmPhotoBatchResult = { _ in .denied }
}

/// 사진 선택기 항목에서 Live Photo의 쌍 영상을 폴더 안에 꺼낸다. 실제 구현은 앱 셸이 PhotosService로 주입한다.
private enum PrintMotionLoaderKey: TestDependencyKey {
    static let testValue: @Sendable (PhotosPickerItem, URL) async -> URL? = { _, _ in nil }
}

public extension DependencyValues {
    /// 움직이는 인화 한 장을 사진 앱에 영상으로 저장한다.
    var videoWriter: @Sendable (URL) async -> FilmPhotoSaveResult {
        get { self[VideoWriterKey.self] }
        set { self[VideoWriterKey.self] = newValue }
    }

    /// 움직이는 연작을 한 번의 변경 요청으로 저장한다.
    var videosWriter: @Sendable ([URL]) async -> FilmPhotoBatchResult {
        get { self[VideosWriterKey.self] }
        set { self[VideosWriterKey.self] = newValue }
    }

    var printMotionLoader: @Sendable (PhotosPickerItem, URL) async -> URL? {
        get { self[PrintMotionLoaderKey.self] }
        set { self[PrintMotionLoaderKey.self] = newValue }
    }
}
