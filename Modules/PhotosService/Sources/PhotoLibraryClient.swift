import Foundation
import ComposableArchitecture
import Photos
import UIKit
import AVFoundation
import ImageIO
import Models
import UniformTypeIdentifiers
import os

public enum PhotoLibraryAccess: Sendable, Equatable {
    case notDetermined, restricted, denied, authorized, limited

    fileprivate init(_ status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .restricted: self = .restricted
        case .denied: self = .denied
        case .authorized: self = .authorized
        case .limited: self = .limited
        @unknown default: self = .restricted
        }
    }
}

/// 사용자의 사진 보관함에서 Live Photo / 영상을 읽어오는 @DependencyClient.
/// MediaPickerFeature 에서 `@Dependency(\.photoLibraryClient)` 로 주입.
@DependencyClient
public struct PhotoLibraryClient: Sendable {
    /// 현재 권한 상태.
    public var authorizationStatus: @Sendable () -> PhotoLibraryAccess = { .notDetermined }

    /// 권한 요청 (readWrite).
    public var requestAuthorization: @Sendable () async -> PhotoLibraryAccess = { .denied }

    /// 권한 범위 내의 모든 Live Photo / 영상 asset 메타 (id + kind + capturedAt + pixelSize).
    public var fetchAuthorizedAssets: @Sendable () async -> [PhotoLibraryAsset] = { [] }

    /// 주어진 localIdentifier 배열에 해당하는 Live Photo / 영상 asset 메타.
    /// PHPicker 결과를 PhotoLibraryAsset 으로 변환할 때 사용.
    public var fetchAssets: @Sendable (_ identifiers: [String]) async -> [PhotoLibraryAsset] = { _ in [] }

    /// 특정 asset 의 썸네일 (jpegData).
    public var loadThumbnail: @Sendable (_ assetID: String) async -> Data?

    /// Live Photo paired video 또는 일반 영상의 임시 파일 URL.
    public var loadVideoURL: @Sendable (_ assetID: String, _ kind: PhotoLibraryAssetKind) async -> URL?

    /// 영상 재생 길이(초). 실패 시 nil.
    public var loadVideoDuration: @Sendable (_ url: URL) async -> TimeInterval?

    /// 구간을 제공하지 않는 기존 클라이언트는 0초부터 시작하는 파일 길이만 전달한다.
    public var loadVideoRange: (@Sendable (URL) async -> CMTimeRange?)? = nil

    public func videoTiming(for url: URL) async -> (sourceStart: TimeInterval, duration: TimeInterval)? {
        if let loadVideoRange {
            guard let range = await loadVideoRange(url), range.start.isNumeric, range.start >= .zero,
                  range.duration.isNumeric, range.duration > .zero else { return nil }
            return (range.start.seconds, range.duration.seconds)
        }
        guard let duration = await loadVideoDuration(url), duration.isFinite, duration > 0 else { return nil }
        return (0, duration)
    }

    /// 영상 표시 크기 (preferredTransform 적용 후).
    public var loadDisplaySize: @Sendable (_ url: URL) async -> CGSize?

    /// 특정 asset 의 촬영일.
    public var loadCapturedAt: @Sendable (_ assetID: String) async -> Date?

    /// 완성된 영상을 사진 보관함에 저장.
    public var saveVideoToPhotoLibrary: @Sendable (_ url: URL) async -> PhotoSaveResult = { _ in .denied }

    public var saveJPEGToPhotoLibrary: @Sendable (_ data: Data) async -> PhotoSaveResult = { _ in .denied }
    public var saveJPEGsToPhotoLibrary: @Sendable (_ data: [Data]) async -> FilmPhotoBatchResult = { _ in .denied }
    /// 움직이는 연작의 영상 2~3개를 `ChalNa-0N.mp4` 순서로 저장한다.
    public var saveVideosToPhotoLibrary: @Sendable (_ urls: [URL]) async -> FilmPhotoBatchResult = { _ in .denied }

    public var videoAvailability: @Sendable (_ assetID: String) -> PhotoVideoAvailability = { _ in .accessRequired }
    public var loadPlayerItem: @Sendable (_ assetID: String) async -> AVPlayerItem? = { _ in nil }
    /// 임시 공유 파일은 사용이 끝나면 호출자가 삭제한다.
    public var loadShareURL: @Sendable (_ assetID: String) async -> URL? = { _ in nil }
    public var photoLibraryChanges: @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } }
}

public typealias PhotoSaveResult = FilmPhotoSaveResult

extension PhotoLibraryClient: FilmPhotoWriting {
    public func saveVideo(at url: URL) async -> FilmPhotoSaveResult {
        await saveVideoToPhotoLibrary(url)
    }
}

// MARK: - DependencyValues

extension PhotoLibraryClient: DependencyKey {
    public static let liveValue = PhotoLibraryClient(
        authorizationStatus: {
            PhotoLibraryAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        },
        requestAuthorization: {
            PhotoLibraryAccess(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
        },
        fetchAuthorizedAssets: {
            await Task.detached(priority: .userInitiated) {
                var assets: [PhotoLibraryAsset] = []

                let liveOptions = PHFetchOptions()
                liveOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let liveFetch = PHAsset.fetchAssets(with: .image, options: liveOptions)
                liveFetch.enumerateObjects { asset, _, _ in
                    guard asset.mediaSubtypes.contains(.photoLive) else { return }
                    assets.append(PhotoLibraryAsset(asset: asset, kind: .livePhoto))
                }

                let videoOptions = PHFetchOptions()
                videoOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let videoFetch = PHAsset.fetchAssets(with: .video, options: videoOptions)
                videoFetch.enumerateObjects { asset, _, _ in
                    assets.append(PhotoLibraryAsset(asset: asset, kind: .video))
                }

                return assets.sorted { lhs, rhs in
                    (lhs.capturedAt ?? .distantPast) > (rhs.capturedAt ?? .distantPast)
                }
            }.value
        },
        fetchAssets: { identifiers in
            guard !identifiers.isEmpty else { return [] }
            return await Task.detached(priority: .userInitiated) {
                let fetch = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
                var byID: [String: PhotoLibraryAsset] = [:]
                fetch.enumerateObjects { asset, _, _ in
                    let kind: PhotoLibraryAssetKind
                    switch asset.mediaType {
                    case .video: kind = .video
                    case .image where asset.mediaSubtypes.contains(.photoLive): kind = .livePhoto
                    case .image: kind = .image
                    default: kind = .unknown
                    }
                    guard kind.hasMotion else { return }
                    byID[asset.localIdentifier] = PhotoLibraryAsset(asset: asset, kind: kind)
                }
                return identifiers.compactMap { byID[$0] }
            }.value
        },
        loadThumbnail: { assetID in
            await loadThumbnailImpl(forAssetID: assetID)
        },
        loadVideoURL: { assetID, kind in
            guard kind.hasMotion else { return nil }
            return await loadVideoURLImpl(forAssetID: assetID, kind: kind)
        },
        loadVideoDuration: { url in
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            return await playableVideoRange(asset)?.duration.seconds
        },
        loadVideoRange: { url in
            await playableVideoRange(AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
        },
        loadDisplaySize: { url in
            let asset = AVURLAsset(url: url)
            guard let track = (try? await asset.loadTracks(withMediaType: .video))?.first else {
                return nil
            }
            let natural = (try? await track.load(.naturalSize)) ?? .zero
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let display = natural.applying(transform)
            let w = abs(display.width)
            let h = abs(display.height)
            guard w > 0, h > 0 else { return nil }
            return CGSize(width: w, height: h)
        },
        loadCapturedAt: { assetID in
            fetchAsset(with: assetID)?.creationDate
        },
        saveVideoToPhotoLibrary: { url in
            await saveToPhotos { $0.addResource(with: .video, fileURL: url, options: nil) }
        },
        saveJPEGToPhotoLibrary: { data in
            await saveToPhotos { request in
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "ChalNa.jpg"
                request.addResource(with: .photo, data: data, options: options)
            }
        },
        saveJPEGsToPhotoLibrary: { images in
            await PhotoBatchWriter.save(images, hasAccess: { await hasPhotoAddAccess() }) { batch in
                try await PHPhotoLibrary.shared().performChanges {
                    for photo in batch {
                        let request = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions()
                        options.originalFilename = photo.filename
                        request.addResource(with: .photo, data: photo.data, options: options)
                    }
                }
            }
        },
        saveVideosToPhotoLibrary: { urls in
            await VideoBatchWriter.save(urls, hasAccess: { await hasPhotoAddAccess() }) { batch in
                try await PHPhotoLibrary.shared().performChanges {
                    for video in batch {
                        let request = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions()
                        options.originalFilename = video.filename
                        request.addResource(with: .video, fileURL: video.url, options: options)
                    }
                }
            }
        },
        videoAvailability: { assetID in
            switch PhotoLibraryAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite)) {
            case .authorized: storedVideoAsset(with: assetID) == nil ? .missing : .available
            case .limited: storedVideoAsset(with: assetID) == nil ? .accessRequired : .available
            case .notDetermined: .authorizationRequired
            case .denied, .restricted: .accessRequired
            }
        },
        loadPlayerItem: { assetID in
            await loadPlayerItemImpl(forAssetID: assetID)
        },
        loadShareURL: { assetID in
            await loadShareURLImpl(forAssetID: assetID)
        },
        photoLibraryChanges: {
            AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                let library = PHPhotoLibrary.shared()
                let observer = PhotoLibraryChanges(continuation: continuation)
                library.register(observer)
                continuation.onTermination = { _ in library.unregisterChangeObserver(observer) }
            }
        }
    )

    public static let testValue = PhotoLibraryClient()
}

public extension DependencyValues {
    var photoLibraryClient: PhotoLibraryClient {
        get { self[PhotoLibraryClient.self] }
        set { self[PhotoLibraryClient.self] = newValue }
    }
}

// MARK: - Public types

public enum PhotoLibraryAssetKind: Sendable, Hashable {
    case video
    case livePhoto
    case image
    case unknown

    public var hasMotion: Bool { self == .video || self == .livePhoto }
}

public struct PhotoLibraryAsset: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: PhotoLibraryAssetKind
    public let capturedAt: Date?
    public let pixelSize: CGSize

    public init(id: String, kind: PhotoLibraryAssetKind, capturedAt: Date?, pixelSize: CGSize) {
        self.id = id
        self.kind = kind
        self.capturedAt = capturedAt
        self.pixelSize = pixelSize
    }

    init(asset: PHAsset, kind: PhotoLibraryAssetKind) {
        self.id = asset.localIdentifier
        self.kind = kind
        self.capturedAt = asset.creationDate
        self.pixelSize = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
    }
}

// MARK: - Internal implementation helpers

private func fetchAsset(with localID: String) -> PHAsset? {
    PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject
}

private func storedVideoAsset(with localID: String) -> PHAsset? {
    let options = PHFetchOptions()
    options.includeHiddenAssets = true
    let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: options).firstObject
    return asset?.mediaType == .video ? asset : nil
}

private func loadPlayerItemImpl(forAssetID localID: String) async -> AVPlayerItem? {
    guard !Task.isCancelled, let asset = storedVideoAsset(with: localID) else { return nil }
    return await requestCancellablePlayerItem(for: asset)
}

private func loadShareURLImpl(forAssetID localID: String) async -> URL? {
    guard !Task.isCancelled, let asset = storedVideoAsset(with: localID) else { return nil }
    let resources = PHAssetResource.assetResources(for: asset)
    guard let index = MotionResourceSelection(resources.map(\.type), kind: .video).videoIndex else { return nil }
    let resource = resources[index]
    let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(ext.isEmpty ? "mov" : ext)
    return await temporaryMovie(resource, at: url)
}

private final class PhotoLibraryChanges: NSObject, PHPhotoLibraryChangeObserver, Sendable {
    private let continuation: AsyncStream<Void>.Continuation

    init(continuation: AsyncStream<Void>.Continuation) {
        self.continuation = continuation
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        continuation.yield(())
    }
}

private func loadThumbnailImpl(forAssetID localID: String) async -> Data? {
    guard let asset = fetchAsset(with: localID) else { return nil }
    return await withCheckedContinuation { continuation in
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        final class ResumeBox {
            var didResume = false
        }
        let box = ResumeBox()
        manager.requestImage(
            for: asset,
            targetSize: CGSize(width: 480, height: 620),
            contentMode: .aspectFill,
            options: options
        ) { image, info in
            guard !box.didResume else { return }
            if (info?[PHImageResultIsDegradedKey] as? Bool) == true {
                return
            }
            box.didResume = true
            continuation.resume(returning: image?.jpegData(compressionQuality: 0.75))
        }
    }
}

private func loadVideoURLImpl(forAssetID localID: String, kind: PhotoLibraryAssetKind) async -> URL? {
    guard let asset = fetchAsset(with: localID) else { return nil }

    let resources = PHAssetResource.assetResources(for: asset)
    guard let index = MotionResourceSelection(resources.map(\.type), kind: kind).videoIndex else { return nil }
    let resource = resources[index]

    let destURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("paired-\(UUID().uuidString).mov")
    return await temporaryMovie(resource, at: destURL)
}

/// 복사기는 실패했을 때 직접 부분 파일을 정리한다. 완성 후 소유권을 받은 파일만 여기에서 지운다.
private func temporaryMovie(_ resource: PHAssetResource, at url: URL) async -> URL? {
    do {
        try await writePHAssetResource(resource, to: url)
    } catch {
        return nil
    }
    guard !Task.isCancelled else {
        try? FileManager.default.removeItem(at: url)
        return nil
    }
    return url
}

private func hasPhotoAddAccess() async -> Bool {
    var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if status == .notDetermined {
        status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    }
    return status == .authorized || status == .limited
}

private func saveToPhotos(_ addResource: @escaping @Sendable (PHAssetCreationRequest) -> Void) async -> PhotoSaveResult {
    guard await hasPhotoAddAccess() else { return .denied }
    let identifier = OSAllocatedUnfairLock<String?>(initialState: nil)
    do {
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            addResource(request)
            let localIdentifier = request.placeholderForCreatedAsset?.localIdentifier
            identifier.withLock { $0 = localIdentifier }
        }
        guard let localIdentifier = identifier.withLock({ $0 }) else {
            return .failed(String(localized: "알 수 없는 오류", bundle: AppLocalization.bundle, locale: AppLocalization.locale))
        }
        return .ok(localIdentifier: localIdentifier)
    } catch {
        return .failed(error.localizedDescription)
    }
}

enum PhotoBatchWriter {
    struct Photo: Sendable, Equatable {
        let filename: String
        let data: Data
    }

    /// 권한을 요청하기 전에 세 장 모두 검사한다. 같은 사진을 여러 칸에 고른 경우도 순번을 유지한다.
    static func save(
        _ images: [Data],
        hasAccess: @Sendable () async -> Bool,
        commit: @Sendable ([Photo]) async throws -> Void
    ) async -> FilmPhotoBatchResult {
        guard (2...3).contains(images.count) else { return .failed }
        var batch: [Photo] = []
        var height: Int?
        for (index, data) in images.enumerated() {
            guard !Task.isCancelled, let pixels = jpegHeight(data),
                  height == nil || height == pixels else { return .failed }
            height = pixels
            batch.append(Photo(filename: "ChalNa-0\(index + 1).jpg", data: data))
        }
        guard !Task.isCancelled else { return .failed }
        guard await hasAccess() else { return .denied }
        guard !Task.isCancelled else { return .failed }
        do {
            try await commit(batch)
            // 변경이 완료됐으면 사진 식별자 조회나 취소 때문에 재저장을 유도하지 않는다.
            return .saved
        } catch {
            return .failed
        }
    }

    private static func jpegHeight(_ data: Data) -> Int? {
        autoreleasepool {
            // 헤더만 남은 이미지도 크기가 읽히므로 종료 마커와 실제 디코딩 결과를 함께 확인한다.
            guard data.suffix(2).elementsEqual([0xff, 0xd9]),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
                  CGImageSourceGetCount(source) == 1,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  properties[kCGImagePropertyPixelWidth] as? Int == 1080,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  height == 1920 || height == 1350,
                  (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else { return nil }
            let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, options),
                  image.width == 1080, image.height == height,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
            return height
        }
    }
}
