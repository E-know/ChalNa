import CoreImage
import Foundation

/// 한 장이면 밝기순 세 색, 합본이면 각 칸의 대표색을 위에서 아래 순서로 놓는다.
/// 색상은 이번 인화에만 쓰고 원본이나 스타일에 보관하지 않는다.
struct PrintPalette: Equatable, Sendable {
    struct RGB: Equatable, Sendable {
        let r: Int
        let g: Int
        let b: Int

        var color: CGColor {
            CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }

        var brightness: Int { 2126 * r + 7152 * g + 722 * b }
        var bucket: Int { (r >> 4) * 256 + (g >> 4) * 16 + (b >> 4) }

        func distance(to other: RGB) -> Int {
            let dr = r - other.r
            let dg = g - other.g
            let db = b - other.b
            let dy = (brightness - other.brightness) / 10_000
            return dr * dr + dg * dg + db * db + 2 * dy * dy
        }
    }

    let colors: [RGB]

    var paper: CGColor {
        // 종이에만 약 16%의 색을 섞는다. 띠 위의 원색과 글자의 대비는 유지한다.
        let tint = Self.average(colors)
        func channel(_ value: Int) -> CGFloat { 0.84 + 0.16 * CGFloat(value) / 255 }
        return CGColor(srgbRed: channel(tint.r), green: channel(tint.g), blue: channel(tint.b), alpha: 1)
    }

    init(photos: [CIImage], context: CIContext, colorSpace: CGColorSpace) throws {
        // 한 컷은 한 장면에서 세 색, 합본은 칸마다 한 색이다(라이브 포토카드는 네 칸까지).
        guard (1...PrintPhotoSet.counts.upperBound).contains(photos.count) else { throw CocoaError(.coderInvalidValue) }
        var result: [RGB] = []
        for photo in photos {
            let samples = try Self.sample(photo, context: context, colorSpace: colorSpace)
            let ranked = try Self.representatives(samples)
            guard let dominant = ranked.first else { throw CocoaError(.fileReadCorruptFile) }
            if photos.count == 1 {
                // 단색·두 색 사진은 실제로 있는 색을 반복한다.
                result = ranked + Array(repeating: dominant, count: 3 - ranked.count)
                result.sort { $0.brightness < $1.brightness }
            } else {
                result.append(dominant)
            }
        }
        try Task.checkCancellation()
        colors = result
    }

    /// 이미지가 놓인 좌표와 종횡비에 관계없이 같은 면적마다 한 점을 읽는다.
    /// 줄이는 과정에서 서로 다른 색의 경계가 새 대표색을 만들지 않게 한다.
    private static func sample(_ image: CIImage, context: CIContext, colorSpace: CGColorSpace) throws -> [RGB] {
        try Task.checkCancellation()
        let rect = image.extent
        guard !rect.isInfinite, !rect.isNull, rect.width > 0, rect.height > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let side = 36
        let sx = CGFloat(side) / rect.width
        let sy = CGFloat(side) / rect.height
        let scale = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: -rect.minX * sx, ty: -rect.minY * sy)
        let preview = image.samplingNearest().transformed(by: scale)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return }
            context.render(preview, toBitmap: address, rowBytes: side * 4,
                           bounds: CGRect(x: 0, y: 0, width: side, height: side),
                           format: .RGBA8, colorSpace: colorSpace)
        }
        try Task.checkCancellation()
        var samples: [RGB] = []
        samples.reserveCapacity(side * side)
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] == 255 {
            samples.append(RGB(r: Int(pixels[index]), g: Int(pixels[index + 1]), b: Int(pixels[index + 2])))
        }
        guard !samples.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return samples
    }

    private static func average(_ pixels: [RGB]) -> RGB {
        var r = 0, g = 0, b = 0
        for pixel in pixels {
            r += pixel.r
            g += pixel.g
            b += pixel.b
        }
        return RGB(r: r / pixels.count, g: g / pixels.count, b: b / pixels.count)
    }

    /// 4비트 RGB 히스토그램에서 넓게 분포하면서 기존 색과 다른 표본을 먼저 뽑는다.
    /// 무작위 초기값과 해시 순서에 의존하지 않는다. 동점일 때는 먼저 읽은 값이 이긴다.
    private static func representatives(_ pixels: [RGB]) throws -> [RGB] {
        var histogram = [Int](repeating: 0, count: 4096)
        for pixel in pixels { histogram[pixel.bucket] += 1 }
        var centers: [RGB] = []
        for _ in 0..<3 {
            try Task.checkCancellation()
            var selected: RGB?
            var best = 0
            for pixel in pixels {
                var distance = centers.isEmpty ? 1 : Int.max
                for center in centers { distance = min(distance, pixel.distance(to: center)) }
                let score = histogram[pixel.bucket] * distance
                if score > best {
                    best = score
                    selected = pixel
                }
            }
            guard let selected else { break }
            centers.append(selected)
        }

        // 각 군집 평균에 가장 가까운 실제 표본을 쓴다. 작은 반사광·잡점은 띠에서 제외한다.
        var groups: [[RGB]] = []
        for _ in 0..<5 {
            try Task.checkCancellation()
            groups = Array(repeating: [], count: centers.count)
            for pixel in pixels {
                var closest = 0
                var distance = Int.max
                for index in centers.indices {
                    let candidate = pixel.distance(to: centers[index])
                    if candidate < distance {
                        distance = candidate
                        closest = index
                    }
                }
                groups[closest].append(pixel)
            }
            let updated = groups.enumerated().map { index, group -> RGB in
                guard !group.isEmpty else { return centers[index] }
                let mean = average(group)
                return group.min { $0.distance(to: mean) < $1.distance(to: mean) } ?? centers[index]
            }
            if updated == centers { break }
            centers = updated
        }
        return groups.indices.filter { groups[$0].count * 100 >= pixels.count }
            .sorted { groups[$0].count > groups[$1].count }
            .map { centers[$0] }
    }
}
