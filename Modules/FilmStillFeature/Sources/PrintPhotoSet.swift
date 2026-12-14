import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct PrintPhotoSet: Equatable, Sendable {
    let id = UUID()
    let images: [CGImage]
    let thumbnails: [Data]
    /// 사진 번호별 Live Photo 선택기 항목. 움직이는 인화를 켤 때만 쌍 영상을 꺼낸다.
    let livePhotos: [PhotosPickerItem?]
    var aspects: [CGFloat] { images.map { CGFloat($0.width) / CGFloat($0.height) } }

    func livePhoto(_ index: Int) -> PhotosPickerItem? {
        livePhotos.indices.contains(index) ? livePhotos[index] : nil
    }

    func isLive(_ index: Int) -> Bool { livePhoto(index) != nil }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    init(images: [CGImage], thumbnails: [Data], livePhotos: [PhotosPickerItem?] = []) throws {
        guard (1...3).contains(images.count), images.count == thumbnails.count,
            images.allSatisfy({ image in
                let limit = PrintPhotoInput.maxSide(single: images.count == 1, landscape: image.width > image.height)
                return min(image.width, image.height) > 0 && max(image.width, image.height) <= limit
            }),
            thumbnails.allSatisfy({ !$0.isEmpty })
        else { throw CocoaError(.coderInvalidValue) }
        self.images = images
        self.thumbnails = thumbnails
        self.livePhotos = livePhotos.isEmpty ? Array(repeating: nil, count: images.count) : livePhotos
        guard self.livePhotos.count == images.count else { throw CocoaError(.coderInvalidValue) }
    }

    static func load(
        _ items: [PhotosPickerItem],
        progress: @escaping @Sendable (_ loaded: Int, _ firstThumbnail: Data?) async -> Void
    ) async throws -> Self {
        // 선택기는 Live Photo도 일반 이미지 형식(`public.jpeg` 등)으로만 알려 준다. 그래서 `PHLivePhoto`를
        // 실제로 받아 본다. 일반 사진은 곧바로 실패하고 Live Photo도 1초 안쪽이라 사진을 읽는 동안 함께 확인한다.
        // 쌍 영상은 움직임을 켤 때 꺼낸다.
        async let live = livePhotoItems(items)
        let photos = try await load(count: items.count, photoAt: { index in
            try await PrintPhotoInput.receive { completion in
                if items.count == 1 {
                    return items[index].loadTransferable(type: SinglePhotoTransfer.self) { result in
                        completion(result.map { $0?.photo })
                    }
                }
                return items[index].loadTransferable(type: PrintPhotoInput.self, completionHandler: completion)
            }
        }, progress: progress)
        return try Self(images: photos.images, thumbnails: photos.thumbnails, livePhotos: await live)
    }

    private static func livePhotoItems(_ items: [PhotosPickerItem]) async -> [PhotosPickerItem?] {
        await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, item) in items.enumerated() {
                group.addTask { (index, (try? await item.loadTransferable(type: PHLivePhoto.self)) != nil) }
            }
            var live = [PhotosPickerItem?](repeating: nil, count: items.count)
            for await (index, isLive) in group where isLive { live[index] = items[index] }
            return live
        }
    }

    static func load(
        count: Int,
        photoAt: @Sendable (Int) async throws -> PrintPhotoInput,
        progress: @escaping @Sendable (Int, Data?) async -> Void
    ) async throws -> Self {
        guard (1...3).contains(count) else { throw CocoaError(.coderInvalidValue) }
        var images: [CGImage] = []
        var thumbnails: [Data] = []
        for index in 0..<count {
            try Task.checkCancellation()
            let photo = try await photoAt(index)
            try Task.checkCancellation()
            images.append(photo.image)
            thumbnails.append(photo.thumbnail)
            await progress(images.count, thumbnails.first)
        }
        try Task.checkCancellation()
        return try Self(images: images, thumbnails: thumbnails)
    }
}

/// 선택기 요청마다 별도 타입을 지정해 단일 사진의 해상도 설정이 다른 요청에 섞이지 않도록 한다.
private struct SinglePhotoTransfer: Transferable {
    let photo: PrintPhotoInput

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            SinglePhotoTransfer(photo: try PrintPhotoInput(contentsOf: file.file, single: true))
        }
    }
}

struct PrintPhotoInput: Transferable {
    let image: CGImage
    let thumbnail: Data

    // 가로 한 장의 최대 픽셀 수는 기존 세 장(1920² × 3)보다 작다.
    fileprivate static func maxSide(single: Bool, landscape: Bool) -> Int {
        single && landscape ? 3 * FilmStillFormat.feed.width : 1920
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            // 선택기가 제공한 URL은 이 클로저 안에서만 유효하다.
            try PrintPhotoInput(contentsOf: file.file)
        }
    }

    static func receive(
        _ begin: (@escaping @Sendable (Result<Self?, any Error>) -> Void) -> Progress
    ) async throws -> Self {
        try Task.checkCancellation()
        // 취소 후 공급자가 완료 콜백을 보내지 않아도 이미 받은 사진을 즉시 해제한다.
        let (results, continuation) = AsyncStream<Result<Self?, any Error>>.makeStream(
            bufferingPolicy: .bufferingOldest(1)
        )
        let request = begin { result in
            continuation.yield(result)
            continuation.finish()
        }
        return try await withTaskCancellationHandler {
            var iterator = results.makeAsyncIterator()
            guard let result = await iterator.next() else { throw CancellationError() }
            try Task.checkCancellation()
            guard let photo = try result.get() else { throw CocoaError(.fileReadCorruptFile) }
            return photo
        } onCancel: {
            continuation.finish()
            request.cancel()
        }
    }

    init(contentsOf url: URL, single: Bool = false) throws {
        self.image = try autoreleasepool {
            try Task.checkCancellation()
            guard url.isFileURL,
                let source = CGImageSourceCreateWithURL(
                    url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
                ),
                let identifier = CGImageSourceGetType(source) as String?,
                UTType(identifier)?.conforms(to: .image) == true
            else { throw CocoaError(.fileReadCorruptFile) }

            let index = CGImageSourceGetPrimaryImageIndex(source)
            guard index < CGImageSourceGetCount(source),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int,
                min(width, height) > 0
            else { throw CocoaError(.fileReadCorruptFile) }
            // EXIF 방향 5~8은 회전·반전을 적용한 뒤 너비와 높이가 바뀐다.
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let landscape = (5...8).contains(orientation) ? height > width : width > height
            let limit = Self.maxSide(single: single, landscape: landscape)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), limit),
                kCGImageSourceDecodeRequest: kCGImageSourceDecodeToSDR,
            ]
            guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary),
                CGImageSourceGetStatusAtIndex(source, index) == .statusComplete,
                max(decoded.width, decoded.height) <= limit
            else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            // 원본 데이터 공급자나 메타데이터를 참조하지 않는 비트맵만 남긴다.
            let finalLimit = Self.maxSide(single: single, landscape: decoded.width > decoded.height)
            return try Self.bitmap(decoded, maxSide: finalLimit)
        }
        try Task.checkCancellation()
        let preview = try Self.bitmap(image, maxSide: 240)
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            bytes, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw CocoaError(.coderInvalidValue) }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.82,
            kCGImageDestinationEmbedThumbnail: false,
        ]
        CGImageDestinationAddImage(destination, preview, options as CFDictionary)
        guard CGImageDestinationFinalize(destination), bytes.length > 0 else {
            throw CocoaError(.coderInvalidValue)
        }
        try Task.checkCancellation()
        self.thumbnail = bytes as Data
    }

    private static func bitmap(_ image: CGImage, maxSide: Int) throws -> CGImage {
        let scale = min(1, CGFloat(maxSide) / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { throw CocoaError(.coderInvalidValue) }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // 투명한 PNG도 JPEG의 흰 바탕과 같은 모습으로 미리 보여준다.
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        guard let result = context.makeImage() else { throw CocoaError(.coderInvalidValue) }
        return result
    }
}
