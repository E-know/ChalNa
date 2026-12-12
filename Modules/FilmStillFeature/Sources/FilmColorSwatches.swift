import CoreImage
import Foundation
import ImageIO
import Models
import UniformTypeIdentifiers

/// 색감 선택기의 순서는 FilmPrint.allCases와 같다. 한 번 축소한 장면으로 모든 색을 비교한다.
public enum FilmColorSwatches {
    private static let videoPreview = JPEGPreviewRenderer()

    public static func make(jpeg: Data) async throws -> [Data] {
        try await videoPreview.make(jpeg: jpeg)
    }

    /// 사진 편집기에서는 동영상에서 읽은 프레임과 기존 렌더링 컨텍스트를 그대로 사용한다.
    static func make(source: CIImage, context: CIContext, colorSpace: CGColorSpace) throws -> [Data] {
        try Task.checkCancellation()
        let target = CGRect(x: 0, y: 0, width: 160, height: 110)
        let scale = max(target.width / source.extent.width, target.height / source.extent.height)
        let fit = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                    tx: target.midX - source.extent.midX * scale,
                                    ty: target.midY - source.extent.midY * scale)
        let resized = source.clampedToExtent().transformed(by: fit, highQualityDownsample: true).cropped(to: target)
        guard let small = context.createCGImage(resized, from: target, format: .RGBA8, colorSpace: colorSpace)
        else { throw CocoaError(.fileReadCorruptFile) }
        let preview = CIImage(cgImage: small)
        let images = try FilmPrint.allCases.map { style in
            try Task.checkCancellation()
            return try autoreleasepool {
                try context.filmJPEG(FilmGrade(style: style).apply(to: preview), colorSpace: colorSpace, quality: 0.9)
            }
        }
        try Task.checkCancellation()
        return images
    }
}

/// 메인 액터에서 시트를 열어도 디코딩과 렌더링은 전용 액터에서 실행한다.
private actor JPEGPreviewRenderer {
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    func make(jpeg: Data) throws -> [Data] {
        try Task.checkCancellation()
        return try autoreleasepool {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 570,
            ] as CFDictionary
            guard jpeg.suffix(2).elementsEqual([0xff, 0xd9]),
                  let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                  CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
                  let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return try FilmColorSwatches.make(source: CIImage(cgImage: frame), context: context, colorSpace: colorSpace)
        }
    }
}

extension CIContext {
    func filmJPEG(_ image: CIImage, colorSpace: CGColorSpace, quality: Double) throws -> Data {
        let key = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let data = jpegRepresentation(of: image, colorSpace: colorSpace, options: [key: quality])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
