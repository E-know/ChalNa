import CoreImage
import CoreText
import UIKit

public enum PrintPaper: String, CaseIterable, Sendable {
    case none, white, ink, palette
}

public struct PrintCover: Equatable, Sendable {
    public var paper: PrintPaper = .none
    public var title = ""

    /// 편집 중 마지막 공백은 다음 단어를 쓰는 데 필요하다. 조합 문자와 이모지는 한 글자로 센다.
    static func normalizedTitle(_ input: String) -> String {
        String(input.prefix(24).map { $0.isNewline || $0 == "\t" ? " " : $0 })
    }
}

/// 편집 화면과 공유하는 좌상단 원점의 출력 픽셀 좌표.
struct PrintCoverGeometry {
    let format: FilmStillFormat
    let paper: PrintPaper
    static let margin: CGFloat = 54
    static let footer: CGFloat = 182

    var canvas: CGRect { CGRect(x: 0, y: 0, width: format.width, height: format.height) }

    var photo: CGRect {
        guard paper != .none else { return canvas }
        return CGRect(x: Self.margin, y: Self.margin, width: canvas.width - 2 * Self.margin,
                      height: canvas.height - Self.margin - Self.footer)
    }

    var ribbon: CGRect {
        CGRect(x: photo.minX, y: photo.maxY + 22, width: photo.width, height: 24)
    }

    var photoInCoreImage: CGRect {
        CGRect(x: photo.minX, y: canvas.height - photo.maxY, width: photo.width, height: photo.height)
    }
}

extension PrintCover {
    /// 전체 캔버스 대신 아래쪽 182픽셀만 비트맵으로 만든 뒤 원래 사진과 한 번에 압축한다.
    func background(format: FilmStillFormat, page: Int? = nil, pageCount: Int = 3,
                    palette: PrintPalette? = nil) throws -> CIImage? {
        guard paper != .none else { return nil }
        let geometry = PrintCoverGeometry(format: format, paper: paper)
        let footer = PrintCoverGeometry.footer
        let sheet: CGColor
        if paper == .palette {
            guard let palette else { throw CocoaError(.coderInvalidValue) }
            sheet = palette.paper
        } else {
            sheet = UIColor((paper == .ink ? FilmStripPaper.ink : .light).color).cgColor
        }
        let ink = UIColor((paper == .ink ? FilmStripPaper.light : .ink).color).cgColor
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: format.width, height: Int(footer),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }

        // CGContext는 좌하단이 원점이다. 구분선과 글자 중심은 아래 영역의 위에서 각각 36, 95px이다.
        context.setFillColor(sheet)
        context.fill(CGRect(x: 0, y: 0, width: geometry.canvas.width, height: footer))
        if paper == .palette, let palette {
            let ribbon = geometry.ribbon
            let width = ribbon.width / CGFloat(palette.colors.count)
            for (index, color) in palette.colors.enumerated() {
                context.setFillColor(color.color)
                context.fill(CGRect(x: ribbon.minX + CGFloat(index) * width, y: geometry.canvas.height - ribbon.maxY,
                                    width: width, height: ribbon.height))
            }
            context.setFillColor(ink)
            context.clip(to: CGRect(x: 0, y: 0, width: geometry.canvas.width,
                                    height: geometry.canvas.height - ribbon.maxY))
        } else {
            context.setFillColor(ink)
            context.setAlpha(0.5)
            context.fill(CGRect(x: geometry.photo.minX, y: footer - 38, width: geometry.photo.width, height: 2))
            context.setAlpha(1)
        }
        context.textMatrix = .identity
        let reserved: CGFloat = page == nil ? 0 : 222
        let titleWidth = geometry.photo.width - reserved
        let titleText = Self.normalizedTitle(title).trimmingCharacters(in: .whitespacesAndNewlines)
        if !titleText.isEmpty {
            let line = CoverLine.fittedTitle(titleText, width: titleWidth, ink: ink)
            line.draw(in: context, x: geometry.photo.minX, width: titleWidth, rightAligned: false)
        }
        if let page {
            guard (2...3).contains(pageCount), (1...pageCount).contains(page) else {
                throw CocoaError(.coderInvalidValue)
            }
            let font = UIFont.monospacedSystemFont(ofSize: 36, weight: .medium)
            let number = CoverLine(String(format: "%02d / %02d", page, pageCount), font: font, ink: ink)
            number.draw(in: context, x: geometry.photo.maxX - reserved, width: reserved, rightAligned: true)
        }
        guard let band = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        let base = CIImage(color: CIColor(cgColor: sheet)).cropped(to: geometry.canvas)
        return CIImage(cgImage: band).composited(over: base)
    }
}

/// Core Text의 문자별 대체 글꼴을 그대로 쓴다. 이모지처럼 윤곽선이 없는 글자는 조판 폭도 함께 잰다.
private struct CoverLine {
    let line: CTLine
    let bounds: CGRect

    init(_ text: String, font: UIFont, ink: CGColor) {
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let type = CTLineGetBoundsWithOptions(line, .excludeTypographicLeading)
        self.line = line
        bounds = glyphs.isEmpty ? type : glyphs.union(type)
    }

    static func fittedTitle(_ text: String, width: CGFloat, ink: CGColor) -> Self {
        var size: CGFloat = 51
        var title = text
        while true {
            let label = title == text ? title : title + "…"
            let result = Self(label, font: .systemFont(ofSize: size, weight: .bold), ink: ink)
            guard result.bounds.width > width, !title.isEmpty else { return result }
            if size > 24 {
                size = max(24, min(size - 1, floor(size * width / result.bounds.width)))
            } else {
                title.removeLast()
            }
        }
    }

    func draw(in context: CGContext, x: CGFloat, width: CGFloat, rightAligned: Bool) {
        let center = PrintCoverGeometry.footer - 95
        let origin = rightAligned ? x + width - bounds.maxX : x - bounds.minX
        context.saveGState()
        context.clip(to: CGRect(x: x, y: 0, width: width, height: PrintCoverGeometry.footer - 38))
        context.textPosition = CGPoint(x: origin, y: (center - bounds.midY).rounded())
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
