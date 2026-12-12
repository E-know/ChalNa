import Foundation
import Photos
import AVFoundation
import UIKit
import UniformTypeIdentifiers
import ImageIO
import Models
import os

/// PHPicker 결과에서 직접 추출한 미디어 한 건.
///
/// `.limited` 사진 권한에서 picker 가 보여주는 사진은 권한 범위 밖일 수 있어서
/// `PHAsset.fetchAssets(withLocalIdentifiers:)` 로 재조회하면 빠진다. 그래서
/// picker 의 `NSItemProvider` 단계에서 영상 파일과 일반 사진 장면을 임시 디렉토리에
/// 미리 꺼내 두고, 이후 파이프라인은 이 값 타입만 보고 동작하도록 한다.
public struct PickedMedia: Sendable, Identifiable, Hashable {
    public let id: String
    public let kind: PhotoLibraryAssetKind
    public let thumbnailData: Data?
    public let videoURL: URL?
    public let capturedAt: Date?
    public let duration: TimeInterval?
    public let sourceStart: TimeInterval
    public let displaySize: CGSize?
    public var lease: ClipSourceLease? = nil

    public init(
        id: String,
        kind: PhotoLibraryAssetKind,
        thumbnailData: Data?,
        videoURL: URL?,
        capturedAt: Date?,
        duration: TimeInterval?,
        displaySize: CGSize?,
        lease: ClipSourceLease? = nil,
        sourceStart: TimeInterval = 0
    ) {
        self.id = id
        self.kind = kind
        self.thumbnailData = thumbnailData
        self.videoURL = videoURL
        self.capturedAt = capturedAt
        self.duration = duration
        self.sourceStart = sourceStart
        self.displaySize = displaySize
        self.lease = lease
    }
}

public protocol PickedMediaLoading: Sendable {
    var id: String { get }
    func load() async -> PickedMedia?
    func load(progress: @escaping @Sendable (Double) -> Void) async -> PickedMedia?
}

public extension PickedMediaLoading {
    func load(progress: @escaping @Sendable (Double) -> Void) async -> PickedMedia? {
        await load()
    }
}

/// Photos의 배열 순서가 달라져도 같은 편집 버전에서 영상과 대체 스틸을 고른다.
/// 실제 전송은 선택된 리소스 한 건만 시도한다.
struct MotionResourceSelection: Sendable {
    let videoIndex: Int?
    let stillIndex: Int?
    let hasEditedMovie: Bool
    let hasEditedStill: Bool

    init(_ types: [PHAssetResourceType], kind: PhotoLibraryAssetKind) {
        hasEditedStill = kind == .livePhoto && types.contains(.fullSizePhoto)
        switch kind {
        case .video:
            let edit = types.firstIndex(of: .fullSizeVideo)
            videoIndex = edit ?? types.firstIndex(of: .video)
            stillIndex = nil
            hasEditedMovie = edit != nil
        case .livePhoto:
            let edit = types.firstIndex(of: .fullSizePairedVideo)
            videoIndex = edit ?? (hasEditedStill ? nil : types.firstIndex(of: .pairedVideo))
            // 편집된 영상에서 첫 프레임을 뽑지 못해도 원본 정지 사진은 노출하지 않는다.
            stillIndex = types.firstIndex(of: .fullSizePhoto) ?? (edit == nil ? types.firstIndex(of: .photo) : nil)
            hasEditedMovie = edit != nil
        case .image, .unknown:
            videoIndex = nil
            stillIndex = nil
            hasEditedMovie = false
        }
    }

    /// 현재 표시 형식이 사진으로 명시된 경우에만 움직임을 끈 편집본을 사진으로 받는다.
    func editedPhotoIndex(for style: PHAsset.PlaybackStyle) -> Int? {
        hasEditedStill && !hasEditedMovie && style == .image ? stillIndex : nil
    }

    /// 편집본의 전송·디코딩 실패나 시간 초과 뒤에는 공급자의 별도 원본 영상을 열지 않는다.
    func canTryAnotherSource(after result: PickedMedia?) -> Bool {
        result == nil && !hasEditedMovie && !hasEditedStill && !Task.isCancelled
    }
}

/// 파일 시간축의 영상 구간을 그대로 읽는다. 트랙을 못 읽었을 때 전체 파일 길이로 추정하지 않는다.
func playableVideoRange(_ asset: AVURLAsset) async -> CMTimeRange? {
    guard !Task.isCancelled,
          let duration = try? await asset.load(.duration),
          let track = try? await asset.loadTracks(withMediaType: .video).first,
          let range = try? await track.load(.timeRange), !Task.isCancelled else { return nil }
    guard let playable = Clip.playableVideoRange(fileDuration: duration, trackRange: range) else { return nil }
    // 일부 파일의 편집 목록에는 트랙 구간 안쪽에도 빈 머리·꼬리가 있다.
    // 가운데 공백은 그대로 두어 원래 시간축과 오디오 지연을 보존한다.
    let edits = try? await track.load(.segments)
    guard !Task.isCancelled else { return nil }
    guard let segments = edits,
          segments.first?.isEmpty == true || segments.last?.isEmpty == true else { return playable }
    guard let first = segments.first(where: { !$0.isEmpty })?.timeMapping.target,
          let last = segments.last(where: { !$0.isEmpty })?.timeMapping.target,
          first.start.isNumeric, last.end.isNumeric, first.start < last.end else { return nil }
    let bounds = CMTimeRange(start: first.start, end: last.end)
    let overlap = CMTimeRangeGetIntersection(playable, otherRange: bounds)
    guard overlap.start.isNumeric, overlap.duration.isNumeric, overlap.duration > .zero else { return nil }
    return overlap
}

public actor PickedMediaLoader: PickedMediaLoading {
    public nonisolated let id: String
    private let assetID: String?
    private let provider: NSItemProvider
    private let idleTimeout: Duration

    public init(assetID: String?, provider: NSItemProvider) {
        self.init(assetID: assetID, provider: provider, idleTimeout: .seconds(60))
    }

    init(assetID: String?, provider: NSItemProvider, idleTimeout: Duration) {
        self.id = assetID ?? UUID().uuidString
        self.assetID = assetID
        self.provider = provider
        self.idleTimeout = idleTimeout
    }

    public func load() async -> PickedMedia? {
        await load(progress: { _ in })
    }

    public func load(progress: @escaping @Sendable (Double) -> Void) async -> PickedMedia? {
        guard !Task.isCancelled else { return nil }
        let asset = accessibleAsset()
        let isMotion = asset?.mediaType == .video || asset?.mediaSubtypes.contains(.photoLive) == true
        let isSharedAlbum = isMotion && asset?.sourceType.contains(.typeCloudShared) == true
        let offersLivePhoto = provider.canLoadObject(ofClass: PHLivePhoto.self)
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let highest = OSAllocatedUnfairLock(initialState: 0.0)
        let report: @Sendable (Double) -> Void = { value in
            let advanced = highest.withLock { previous in
                guard value > previous else { return false }
                previous = value
                return true
            }
            if advanced { progress(value) }
        }

        // 선택기는 현재 버전을 요청한다. 보관함에서 편집본이 확인되면 해당 버전을
        // 명시적으로 고정하고, 전송이 실패해도 다른 표현을 열지 않는다.
        let kind: PhotoLibraryAssetKind = asset?.mediaType == .video ? .video : .livePhoto
        let resources = isMotion ? asset.map { PHAssetResource.assetResources(for: $0) } ?? [] : []
        let selection = MotionResourceSelection(resources.map(\.type), kind: kind)
        if selection.hasEditedStill && !selection.hasEditedMovie {
            guard let asset, let index = selection.editedPhotoIndex(for: asset.playbackStyle) else { return nil }
            let still = resources[index]
            return await attempt(progress: report) { folder, transfer in
                let copy = Self.makeURL(in: folder, extension: (still.originalFilename as NSString).pathExtension)
                guard await Self.write(still, to: copy, transfer: transfer, upTo: 0.5) else { return nil }
                return await self.encodePhoto(copy: copy, capturedAt: asset.creationDate, in: folder, transfer: transfer)
            }
        }
        if isSharedAlbum || selection.hasEditedMovie {
            let item = await read(resources, selection: selection, kind: kind, capturedAt: asset?.creationDate, progress: report)
            if !selection.canTryAnotherSource(after: item) { return item }
        }

        if offersLivePhoto, let photo = await livePhoto(progress: report) {
            // 객체를 받기 전에 공급자가 멈추면 기존 동영상 대체 경로를 유지한다.
            // 받은 뒤에는 전송 시간 초과가 발생해도 편집본 유무를 잊지 않는다.
            let paired = PHAssetResource.assetResources(for: photo)
            let live = MotionResourceSelection(paired.map(\.type), kind: .livePhoto)
            let item = await read(paired, selection: live, kind: .livePhoto, capturedAt: asset?.creationDate) { fraction in
                report(0.6 + fraction * 0.4)
            }
            if !live.canTryAnotherSource(after: item) { return item }
        }

        if let movieType = types.first(where: { $0.conforms(to: .movie) })?.identifier {
            let kind: PhotoLibraryAssetKind = offersLivePhoto || asset?.mediaSubtypes.contains(.photoLive) == true ? .livePhoto : .video
            if let item = await attempt(progress: report, { folder, transfer in
                await self.readMovie(type: movieType, kind: kind, capturedAt: asset?.creationDate, in: folder, transfer: transfer)
            }) { return item }
        }

        if isMotion, !isSharedAlbum {
            return await read(resources, selection: selection, kind: kind, capturedAt: asset?.creationDate, progress: report)
        }

        // 실패한 Live Photo나 동영상의 정지 썸네일을 새 장면으로 오인하지 않는다.
        guard !isMotion, !offersLivePhoto,
              !types.contains(where: { $0.conforms(to: .movie) || $0.conforms(to: .video) || $0.conforms(to: .livePhoto) }),
              let type = types.first(where: { $0.conforms(to: .image) }) else { return nil }
        return await attempt(progress: report) { folder, transfer in
            await self.readPhoto(type: type.identifier, capturedAt: asset?.creationDate, in: folder, transfer: transfer)
        }
    }

    /// 원본 표현마다 독립된 대기 한도·파일을 쓴다. 실패한 요청의 늦은 콜백이 다음 후보를 덮지 않는다.
    private func attempt(progress: @escaping @Sendable (Double) -> Void,
                         _ read: @escaping @Sendable (URL, PickedMediaTransfer) async -> PickedMedia?) async -> PickedMedia? {
        guard !Task.isCancelled else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)", isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) }
        catch { return nil }

        let transfer = PickedMediaTransfer(idleTimeout: idleTimeout, onProgress: progress)
        let item = await transfer.run { await read(folder, transfer) }
        // 폴더는 여기에서만 만든다. 취소 뒤 공급자 콜백이 늦게 와도 새 파일을 만들 수 없다.
        guard var item, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        item.lease = ClipSourceLease { try? FileManager.default.removeItem(at: folder) }
        progress(1)
        return Task.isCancelled ? nil : item
    }

    private func livePhoto(progress: @escaping @Sendable (Double) -> Void) async -> PHLivePhoto? {
        let transfer = PickedMediaTransfer(idleTimeout: idleTimeout, onProgress: progress)
        return await transfer.run {
            await self.loadLiveObject(progress: transfer.progress(upTo: 0.6))
        }
    }

    private func loadLiveObject(progress: @escaping @Sendable (Double) -> Void) async -> PHLivePhoto? {
        await loadFromProvider(progress: progress) { complete in
            provider.loadObject(ofClass: PHLivePhoto.self) { object, _ in complete(object as? PHLivePhoto) }
        }
    }

    private func copyRepresentation(type: String, in folder: URL,
                                    progress: @escaping @Sendable (Double) -> Void) async -> URL? {
        await loadFromProvider(progress: progress) { complete in
            provider.loadFileRepresentation(forTypeIdentifier: type) { source, _ in
                guard let source, source.isFileURL else { complete(nil); return }
                // 이 URL은 공급자의 콜백이 반환되면 만료된다.
                let destination = Self.makeURL(in: folder, extension: source.pathExtension)
                do {
                    try FileManager.default.copyItem(at: source, to: destination)
                    complete(destination)
                } catch {
                    complete(nil)
                }
            }
        }
    }

    private func readMovie(type: String, kind: PhotoLibraryAssetKind, capturedAt: Date?,
                           in folder: URL, transfer: PickedMediaTransfer) async -> PickedMedia? {
        guard let url = await copyRepresentation(type: type, in: folder, progress: transfer.progress(upTo: 0.95))
        else { return nil }
        return await makeMedia(url: url, kind: kind, capturedAt: capturedAt, still: nil, transfer: transfer)
    }

    private func readPhoto(type: String, capturedAt: Date?, in folder: URL,
                           transfer: PickedMediaTransfer) async -> PickedMedia? {
        guard let copy = await copyRepresentation(type: type, in: folder, progress: transfer.progress(upTo: 0.5))
        else { return nil }
        return await encodePhoto(copy: copy, capturedAt: capturedAt, in: folder, transfer: transfer)
    }

    private func encodePhoto(copy: URL, capturedAt: Date?, in folder: URL,
                             transfer: PickedMediaTransfer) async -> PickedMedia? {
        defer { try? FileManager.default.removeItem(at: copy) }
        transfer.receivedBytes()
        let url = Self.makeURL(in: folder, extension: "mov")
        guard !Task.isCancelled,
              let scene = try? await StillPhotoMovie.shared.make(from: copy, to: url, progress: transfer.progress(upTo: 0.98)),
              !Task.isCancelled else { return nil }
        return PickedMedia(id: id, kind: .image, thumbnailData: scene.thumbnail, videoURL: url,
                           capturedAt: capturedAt ?? scene.capturedAt, duration: StillPhotoMovie.duration,
                           displaySize: scene.size)
    }

    private func accessibleAsset() -> PHAsset? {
        guard let assetID else { return nil }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: options).firstObject,
              asset.mediaType == .video || asset.mediaType == .image else { return nil }
        return asset
    }

    private func read(_ resources: [PHAssetResource], selection: MotionResourceSelection, kind: PhotoLibraryAssetKind,
                      capturedAt: Date?, progress: @escaping @Sendable (Double) -> Void) async -> PickedMedia? {
        guard let index = selection.videoIndex else { return nil }
        let video = resources[index]
        let still = selection.stillIndex.map { resources[$0] }
        return await attempt(progress: progress) { folder, transfer in
            let url = Self.makeURL(in: folder, extension: (video.originalFilename as NSString).pathExtension)
            guard await Self.write(video, to: url, transfer: transfer, upTo: 0.95) else { return nil }
            return await self.makeMedia(url: url, kind: kind, capturedAt: capturedAt, still: still, transfer: transfer)
        }
    }

    private func makeMedia(url: URL, kind: PhotoLibraryAssetKind, capturedAt: Date?, still: PHAssetResource?,
                           transfer: PickedMediaTransfer) async -> PickedMedia? {
        guard !Task.isCancelled else { return nil }
        guard let meta = await Self.loadVideoMetadata(url: url) else { return nil }
        var thumbnail = meta.thumbnail
        if thumbnail == nil, meta.displaySize != nil,
           let still, kind == .livePhoto, !Task.isCancelled {
            thumbnail = await Self.stillImageJPEG(from: still, in: url.deletingLastPathComponent(), transfer: transfer)
        }
        guard let thumbnail, !Task.isCancelled else { return nil }
        return PickedMedia(id: id, kind: kind, thumbnailData: thumbnail, videoURL: url,
                           capturedAt: meta.capturedAt ?? capturedAt, duration: meta.range.duration.seconds,
                           displaySize: meta.displaySize, sourceStart: meta.range.start.seconds)
    }

    private func loadFromProvider<Value: Sendable>(progress: @escaping @Sendable (Double) -> Void,
                                                   start: (@escaping @Sendable (Value?) -> Void) -> Progress) async -> Value? {
        guard !Task.isCancelled else { return nil }
        let (values, completion) = AsyncStream<Value>.makeStream()
        let request = start { value in
            if let value { completion.yield(value) }
            completion.finish()
        }
        let observation = request.observe(\.fractionCompleted, options: [.initial, .new]) { value, _ in
            progress(value.fractionCompleted)
        }
        defer {
            observation.invalidate()
            if Task.isCancelled { request.cancel() }
        }
        var iterator = values.makeAsyncIterator()
        return await iterator.next()
    }

    private static func makeURL(in folder: URL, extension ext: String) -> URL {
        folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext.isEmpty ? "mov" : ext)
    }

    private static func write(_ resource: PHAssetResource, to url: URL, transfer: PickedMediaTransfer, upTo: Double) async -> Bool {
        guard !Task.isCancelled, FileManager.default.createFile(atPath: url.path, contents: nil) else { return false }
        var keepFile = false
        defer { if !keepFile { try? FileManager.default.removeItem(at: url) } }
        guard let file = try? FileHandle(forWritingTo: url) else { return false }
        let output = OSAllocatedUnfairLock<FileHandle?>(initialState: file)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = transfer.progress(upTo: upTo)
        let (values, completion) = AsyncStream<Bool>.makeStream()
        let manager = PHAssetResourceManager.default()
        let request = manager.requestData(for: resource, options: options) { data in
            do {
                try output.withLock { handle in try handle?.write(contentsOf: data) }
                if !data.isEmpty { transfer.receivedBytes() }
            } catch {
                completion.finish()
            }
        } completionHandler: { error in
            if error == nil { completion.yield(true) }
            completion.finish()
        }
        var iterator = values.makeAsyncIterator()
        let written = await iterator.next() == true && !Task.isCancelled
        if !written { manager.cancelDataRequest(request) }
        do {
            try output.withLock { handle in
                defer { handle = nil }
                try handle?.close()
            }
            keepFile = written
        } catch {}
        return keepFile
    }

    // MARK: - Metadata from local file

    private struct VideoMetadata {
        var thumbnail: Data?
        var capturedAt: Date?
        var range: CMTimeRange
        var displaySize: CGSize?
    }

    private static func loadVideoMetadata(url: URL) async -> VideoMetadata? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let range = await playableVideoRange(asset) else { return nil }
        async let thumb = firstFrameJPEG(asset: asset, range: range)
        async let date  = creationDate(asset: asset)
        async let size  = loadDisplaySize(asset: asset)
        return await VideoMetadata(thumbnail: thumb, capturedAt: date, range: range, displaySize: size)
    }

    private static func firstFrameJPEG(asset: AVURLAsset, range: CMTimeRange) async -> Data? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 620)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var image = try? await generator.image(at: range.start).image
        if image == nil, !Task.isCancelled {
            // 가변 프레임 영상은 정확한 첫 시각에 표본이 없을 수 있다. 실제 영상 구간에서만 찾는다.
            let tick = CMTime(value: 1, timescale: max(60_000, range.duration.timescale))
            generator.requestedTimeToleranceAfter = max(.zero, range.duration - tick)
            image = try? await generator.image(at: range.start).image
        }
        guard let image, !Task.isCancelled else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.75)
    }

    private static func stillImageJPEG(from photoResource: PHAssetResource, in folder: URL,
                                       transfer: PickedMediaTransfer) async -> Data? {
        let ext = (photoResource.originalFilename as NSString).pathExtension
        let destURL = makeURL(in: folder, extension: ext.isEmpty ? "heic" : ext)
        defer { try? FileManager.default.removeItem(at: destURL) }
        guard await write(photoResource, to: destURL, transfer: transfer, upTo: 0.98) else { return nil }
        return downscaledJPEG(fileURL: destURL, maxPixel: 620)
    }

    private static func downscaledJPEG(fileURL: URL, maxPixel: CGFloat) -> Data? {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.75)
    }

    private static func creationDate(asset: AVURLAsset) async -> Date? {
        do {
            let metadata = try await asset.load(.commonMetadata)
            guard let item = metadata.first(where: { $0.commonKey == .commonKeyCreationDate }) else {
                return nil
            }
            return try await item.load(.dateValue)
        } catch {
            return nil
        }
    }

    private static func loadDisplaySize(asset: AVURLAsset) async -> CGSize? {
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let display = natural.applying(transform)
            let w = abs(display.width), h = abs(display.height)
            return (w > 0 && h > 0) ? CGSize(width: w, height: h) : nil
        } catch {
            return nil
        }
    }
}
