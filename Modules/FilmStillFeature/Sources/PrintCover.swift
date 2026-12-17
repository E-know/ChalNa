import CoreImage
import CoreText
import UIKit

public enum PrintPaper: String, CaseIterable, Sendable {
    /// 표지 탭의 순서다. 저장은 이름(rawValue)으로 하므로 순서를 바꿔도 된다.
    /// `custom` 은 사용자가 iOS 색 선택기로 고른 색(`PrintCover.color`)이다.
    case none, ink, white, palette, custom

    /// 라이브 포토카드의 표지. 표지 없이는 흰 종이와 같아서 `없음`이 없고 먹지가 기본이다(2026-12-17 사용자 결정).
    static let photocard = allCases.filter { $0 != .none }
    /// 필름의 표지. `없음`은 장면을 가장자리까지 채운다.
    static let film = allCases

    /// 표지 없는 인화지와 같은 색의 표지. 흰 인화지(`"white"`)는 백지, 검정 인화지는 먹지다.
    init(matching strip: FilmStripPaper) {
        self = strip == .ink ? .ink : Self(rawValue: strip.rawValue) ?? .ink
    }
}

public struct PrintCover: Equatable, Sendable {
    public var paper: PrintPaper = .none
    public var title = ""
    /// `custom` 표지의 종이색. 다른 표지에서는 쓰지 않지만 다시 고를 때 이어서 쓴다.
    public var color = PrintPaperColor.initial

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
        switch paper {
        case .palette:
            guard let palette else { throw CocoaError(.coderInvalidValue) }
            sheet = palette.paper
        case .custom:
            sheet = color.cgColor
        default:
            sheet = UIColor((paper == .ink ? FilmStripPaper.ink : .light).color).cgColor
        }
        // 글자와 구분선은 종이와 대비가 큰 쪽이다. 먹지는 밝은 글자, 백지·팔레트는 어두운 글자가 된다.
        let ink = UIColor(Self.ink(on: sheet).color).cgColor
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

    /// 종이 위 글자색. 밝은 글자와 어두운 글자 중 WCAG 대비가 큰 쪽이다.
    static func ink(on sheet: CGColor) -> FilmStripPaper {
        let paper = PrintPaperColor(sheet).luminance
        let light = PrintPaperColor(UIColor(FilmStripPaper.light.color).cgColor).luminance
        let dark = PrintPaperColor(UIColor(FilmStripPaper.ink.color).cgColor).luminance
        func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        return contrast(paper, light) > contrast(paper, dark) ? .light : .ink
    }
}

/// 사용자가 고른 표지 종이색. sRGB 0...1 이고 불투명하다.
public struct PrintPaperColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        func clamp(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        self.red = clamp(red)
        self.green = clamp(green)
        self.blue = clamp(blue)
    }

    /// 넓은 색역(Display P3 등)의 색은 sRGB 로 바꾼 뒤 범위 밖을 자른다. 출력 JPEG·영상이 sRGB 이기 때문이다.
    init(_ color: CGColor) {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB).flatMap {
            color.converted(to: $0, intent: .defaultIntent, options: nil)
        }
        let parts = (srgb ?? color).components ?? []
        if parts.count >= 3 {
            self.init(red: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2]))
        } else {
            let gray = Double(parts.first ?? 0)
            self.init(red: gray, green: gray, blue: gray)
        }
    }

    /// 처음 색 선택기를 열 때의 색. 앱의 강조색(#913A2C)이다.
    static let initial = Self(red: 0x91 / 255, green: 0x3A / 255, blue: 0x2C / 255)

    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1)
    }

    /// WCAG 상대 휘도.
    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// 저장용 `RRGGBB`. 8비트로 반올림한다.
    var hex: String {
        String(format: "%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()),
               Int((blue * 255).rounded()))
    }

    init?(hexString hex: String) {
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let value = Int(hex, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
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
