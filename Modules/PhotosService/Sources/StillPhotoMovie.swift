import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 내려받기는 동시에 하되, 디코딩한 원본과 H.264 인코더는 한 번에 한 장만 보유한다.
actor StillPhotoMovie {
    static let shared = StillPhotoMovie()
    static let duration: TimeInterval = 3
    private static let fps = 30
    private static let maxSide = 3840
    private static let maxPixels = 3840 * 2160

    struct Scene: Sendable {
        let thumbnail: Data
        let size: CGSize
        let capturedAt: Date?
    }

    // await 중에도 다른 호출이 이 액터에 진입할 수 있으므로 다음 차례에 명시적으로 넘긴다.
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func make(from url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Scene {
        try Task.checkCancellation()
        if busy { await withCheckedContinuation { waiting.append($0) } }
        busy = true
        defer {
            if waiting.isEmpty { busy = false }
            else { waiting.removeFirst().resume() }
        }
        try Task.checkCancellation()
        let (frame, scene) = try autoreleasepool { try Self.decode(url) }
        try Task.checkCancellation()
        progress(0.1)

        let width = CVPixelBufferGetWidth(frame)
        let height = CVPixelBufferGetHeight(frame)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: min(20_000_000, max(1_500_000, width * height * 4)),
                AVVideoExpectedSourceFrameRateKey: Self.fps,
                AVVideoMaxKeyFrameIntervalKey: Self.fps * 3,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw CocoaError(.coderInvalidValue) }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw CocoaError(.coderInvalidValue) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        var complete = false
        defer {
            if !complete {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: destination)
            }
        }

        writer.startSession(atSourceTime: .zero)
        let count = Int(Self.duration) * Self.fps
        // 같은 읽기 전용 프레임을 반복한다. 어느 지점으로 트림하거나 탐색해도 장면이 존재한다.
        for index in 0..<count {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(2))
            }
            let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(Self.fps))
            guard adaptor.append(frame, withPresentationTime: time) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
            progress(0.1 + 0.85 * Double(index + 1) / Double(count))
        }
        try Task.checkCancellation()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(count), timescale: CMTimeScale(Self.fps)))
        input.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        complete = true
        progress(1)
        return scene
    }

    private static func decode(_ url: URL) throws -> (CVPixelBuffer, Scene) {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let identifier = CGImageSourceGetType(source) as String?,
              UTType(identifier)?.conforms(to: .image) == true else { throw CocoaError(.fileReadCorruptFile) }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard index < CGImageSourceGetCount(source),
              let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { throw CocoaError(.fileReadCorruptFile) }

        let areaScale = sqrt(Double(maxPixels) / (Double(w) * Double(h)))
        let limit = min(maxSide, Int((Double(max(w, h)) * min(1, areaScale)).rounded(.down)))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceDecodeRequest: kCGImageSourceDecodeToSDR,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete,
              max(image.width, image.height) <= limit, min(image.width, image.height) > 0
        else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()

        // EXIF 보정 후의 좌표를 쓴다. H.264에 맞춰 짝수로 정리하되 인화 비율로 미리 자르지 않는다.
        // ImageIO가 짧은 변을 반올림해 총 픽셀 수가 상한을 조금 넘은 경우도 처리한다.
        let safeScale = min(1, sqrt(CGFloat(maxPixels) / CGFloat(image.width * image.height)))
        let scale = max(safeScale, 16 / CGFloat(min(image.width, image.height)))
        let width = max(16, Int(CGFloat(image.width) * scale / 2) * 2)
        let height = max(16, Int(CGFloat(image.height) * scale / 2) * 2)
        guard max(width, height) <= maxSide, width * height <= maxPixels else { throw CocoaError(.coderInvalidValue) }
        let buffer = try pixelBuffer(image, width: width, height: height)
        let scene = Scene(thumbnail: try thumbnail(image), size: CGSize(width: width, height: height),
                          capturedAt: captureDate(props))
        return (buffer, scene)
    }

    private static func pixelBuffer(_ image: CGImage, width: Int, height: Int) throws -> CVPixelBuffer {
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        var result: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &result) == kCVReturnSuccess,
              let buffer = result, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess
        else { throw CocoaError(.coderInvalidValue) }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw CocoaError(.coderInvalidValue) }
        _ = try draw(image, width: width, height: height, data: address, rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        return buffer
    }

    private static func thumbnail(_ image: CGImage) throws -> Data {
        let scale = min(1, 620 / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let context = try draw(image, width: width, height: height, data: nil, rowBytes: 0)
        let bytes = NSMutableData()
        guard let thumbnail = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.coderInvalidValue) }
        CGImageDestinationAddImage(destination, thumbnail, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination), bytes.length > 0 else { throw CocoaError(.coderInvalidValue) }
        return bytes as Data
    }

    private static func draw(_ image: CGImage, width: Int, height: Int,
                             data: UnsafeMutableRawPointer?, rowBytes: Int) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: data, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: rowBytes, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                          CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { throw CocoaError(.coderInvalidValue) }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return context
    }

    /// 촬영일이 없으면 저장 시각이나 파일 수정일을 대신 쓰지 않는다.
    private static func captureDate(_ properties: [CFString: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let value = exif[kCGImagePropertyExifDateTimeOriginal] as? String, value.count == 19 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String {
            guard offset.count == 6, offset.first == "+" || offset.first == "-",
                  offset.dropFirst(3).first == ":",
                  let hours = Int(offset.dropFirst().prefix(2)), (0...14).contains(hours),
                  let minutes = Int(offset.suffix(2)), (0...59).contains(minutes),
                  hours < 14 || minutes == 0 else { return nil }
            formatter.timeZone = TimeZone(secondsFromGMT: (offset.first == "-" ? -1 : 1) * (hours * 3600 + minutes * 60))
        } else {
            formatter.timeZone = .current
        }
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else { return nil }
        return date
    }
}
