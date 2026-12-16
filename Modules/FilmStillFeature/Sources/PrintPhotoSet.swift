import CoreGraphics
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// 시스템 선택기가 넘겨준 사진 한 장. 공급자는 어느 스레드에서든 불러오기를 요청할 수 있다.
public struct PickedPrintPhoto: @unchecked Sendable, Equatable {
    public let provider: NSItemProvider
    /// 사진 앱의 식별자. 보관함을 지정한 선택기만 준다(읽기 권한은 필요 없다).
    public let assetID: String?

    public init(_ provider: NSItemProvider, assetID: String? = nil) {
        self.provider = provider
        self.assetID = assetID
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.provider === rhs.provider && lhs.assetID == rhs.assetID
    }
}

public struct PrintPhotoSet: Equatable, Sendable {
    /// 편집기에 사진을 담은 순서 그대로의 한 장. 사진별 상태(구도·색감·Live Photo 영상)는 `id` 를 키로 둔다.
    public struct Photo: Sendable {
        var id = UUID()
        let image: CGImage
        let thumbnail: Data
        /// Live Photo일 때만 있다. 사진 확인 화면이나 편집기가 쌍 영상을 꺼낸다.
        var livePhoto: PickedPrintPhoto?
    }

    /// 라이브 포토카드는 사진 3장이나 4장으로 만든다.
    static let counts = 3...4

    /// 편집기 하나의 묶음. 사진을 바꿔도 같다.
    let id = UUID()
    /// 순서·교체·빼기·추가마다 1씩 커진다. 렌더러는 더 오래된 묶음을 받지 않는다.
    private(set) var revision = 0
    private(set) var photos: [Photo]

    var images: [CGImage] { photos.map(\.image) }
    var thumbnails: [Data] { photos.map(\.thumbnail) }
    var photoIDs: [UUID] { photos.map(\.id) }
    /// 사진 번호별 Live Photo 선택 항목. 사진 확인 화면이나 편집기가 쌍 영상을 꺼낸다.
    var livePhotos: [PickedPrintPhoto?] { photos.map(\.livePhoto) }
    var aspects: [CGFloat] { images.map { CGFloat($0.width) / CGFloat($0.height) } }

    func livePhoto(_ index: Int) -> PickedPrintPhoto? {
        photos.indices.contains(index) ? photos[index].livePhoto : nil
    }

    func isLive(_ index: Int) -> Bool { livePhoto(index) != nil }

    func index(of id: UUID) -> Int? { photos.firstIndex { $0.id == id } }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.revision == rhs.revision }

    init(images: [CGImage], thumbnails: [Data], livePhotos: [PickedPrintPhoto?] = []) throws {
        guard images.count == thumbnails.count, livePhotos.isEmpty || livePhotos.count == images.count
        else { throw CocoaError(.coderInvalidValue) }
        try self.init(photos: images.indices.map { index in
            Photo(image: images[index], thumbnail: thumbnails[index],
                  livePhoto: livePhotos.isEmpty ? nil : livePhotos[index])
        })
    }

    init(photos: [Photo]) throws {
        guard Self.isValid(photos) else { throw CocoaError(.coderInvalidValue) }
        self.photos = photos
    }

    /// 3~4장이고, 사진마다 해상도 상한 안에 있어야 한다.
    static func isValid(_ photos: [Photo]) -> Bool {
        counts.contains(photos.count) && photos.allSatisfy { photo in
            let image = photo.image
            return min(image.width, image.height) > 0 && max(image.width, image.height) <= PrintPhotoInput.maxSide
                && !photo.thumbnail.isEmpty
        }
    }

    // MARK: - 편집

    /// 바뀐 묶음이 유효할 때만 반영한다. 실패하면 그대로 둔다.
    private mutating func update(_ change: (inout [Photo]) -> Void) -> Bool {
        var next = photos
        change(&next)
        guard Self.isValid(next) else { return false }
        photos = next
        revision += 1
        return true
    }

    @discardableResult
    mutating func move(from source: Int, to destination: Int) -> Bool {
        guard photos.indices.contains(source), photos.indices.contains(destination), source != destination
        else { return false }
        return update { $0.insert($0.remove(at: source), at: destination) }
    }

    @discardableResult
    mutating func remove(at index: Int) -> Bool {
        guard photos.indices.contains(index) else { return false }
        return update { $0.remove(at: index) }
    }

    /// 같은 자리에 다른 사진을 넣는다. 새 사진은 새 ID를 갖는다.
    @discardableResult
    mutating func replace(at index: Int, with photo: Photo) -> Bool {
        guard photos.indices.contains(index) else { return false }
        return update { $0[index] = photo }
    }

    /// 뒤에 붙인다.
    @discardableResult
    mutating func append(_ added: [Photo]) -> Bool {
        guard !added.isEmpty else { return false }
        return update { $0 += added }
    }

    static func load(
        _ items: [PickedPrintPhoto],
        progress: @escaping @Sendable (_ loaded: Int, _ firstThumbnail: Data?) async -> Void
    ) async throws -> Self {
        // Live Photo는 `PHLivePhoto` 를 실제로 받아 본다. 일반 사진은 곧바로 실패하고 Live Photo도 1초 안쪽이라
        // 사진을 읽는 동안 함께 확인한다. 쌍 영상은 따로 꺼낸다(`printMotionLoader`).
        async let live = livePhotoItems(items)
        let photos = try await load(count: items.count, photoAt: { index in
            let provider = items[index].provider
            let type = PrintPhotoInput.imageType(provider)
            return try await PrintPhotoInput.receive { completion in
                provider.loadFileRepresentation(for: type) { url, _, error in
                    // 공급자가 준 URL은 이 클로저 안에서만 유효하다.
                    guard let url else { return completion(.failure(error ?? CocoaError(.fileReadCorruptFile))) }
                    completion(Result { try PrintPhotoInput(contentsOf: url) })
                }
            }
        }, progress: progress)
        return try Self(images: photos.images, thumbnails: photos.thumbnails, livePhotos: await live)
    }

    /// 교체·추가할 사진 한 장. Live Photo인지 함께 확인한다.
    static func loadPhoto(_ item: PickedPrintPhoto) async throws -> Photo {
        async let live = isLivePhoto(item)
        let provider = item.provider
        let type = PrintPhotoInput.imageType(provider)
        let input = try await PrintPhotoInput.receive { completion in
            provider.loadFileRepresentation(for: type) { url, _, error in
                guard let url else { return completion(.failure(error ?? CocoaError(.fileReadCorruptFile))) }
                completion(Result { try PrintPhotoInput(contentsOf: url) })
            }
        }
        return Photo(image: input.image, thumbnail: input.thumbnail, livePhoto: await live ? item : nil)
    }

    private static func livePhotoItems(_ items: [PickedPrintPhoto]) async -> [PickedPrintPhoto?] {
        await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, item) in items.enumerated() {
                group.addTask { (index, await isLivePhoto(item)) }
            }
            var live = [PickedPrintPhoto?](repeating: nil, count: items.count)
            for await (index, isLive) in group where isLive { live[index] = items[index] }
            return live
        }
    }

    /// 공급자가 Live Photo를 내줄 수 있다고 알려도 실제로 받아 본다. 일반 사진은 곧바로 false다.
    private static func isLivePhoto(_ item: PickedPrintPhoto) async -> Bool {
        guard item.provider.canLoadObject(ofClass: PHLivePhoto.self) else { return false }
        return await withCheckedContinuation { continuation in
            _ = item.provider.loadObject(ofClass: PHLivePhoto.self) { object, _ in
                continuation.resume(returning: object is PHLivePhoto)
            }
        }
    }

    static func load(
        count: Int,
        photoAt: @Sendable (Int) async throws -> PrintPhotoInput,
        progress: @escaping @Sendable (Int, Data?) async -> Void
    ) async throws -> Self {
        guard counts.contains(count) else { throw CocoaError(.coderInvalidValue) }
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

struct PrintPhotoInput {
    let image: CGImage
    let thumbnail: Data

    /// 긴 변의 상한. 네 장이어도 출력(1080×1920)의 한 칸보다 크다.
    static let maxSide = 1920

    /// 공급자에 등록된 사진 형식(HEIC·JPEG 등). Live Photo 묶음은 사진 파일이 아니라서 건너뛴다.
    static func imageType(_ provider: NSItemProvider) -> UTType {
        provider.registeredContentTypes.first { type in
            type.conforms(to: .image) && !type.conforms(to: .livePhoto) && !type.conforms(to: .package)
        } ?? .image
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

    init(contentsOf url: URL) throws {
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
            let limit = Self.maxSide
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
            return try Self.bitmap(decoded, maxSide: limit)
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

    static func bitmap(_ image: CGImage, maxSide: Int) throws -> CGImage {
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
