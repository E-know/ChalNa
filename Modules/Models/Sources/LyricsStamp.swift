import UIKit

/// 미리보기와 합성이 공유하는 가사 한 소절. frame은 영상 캔버스의 좌상단 기준이다.
public struct LyricsStamp {
    public let image: CGImage
    public let frame: CGRect

    public init?(text: String, renderSize: CGSize) {
        guard !text.isEmpty, renderSize.width > 0, renderSize.height > 0 else { return nil }
        let width = renderSize.width
        let font = LabelText.uiFont(px: width * 0.05)
        let padX = ceil(font.pointSize * 0.45)
        let padY = ceil(font.pointSize * 0.2)
        // 촬영일에 관계없이 시각·날짜 두 줄의 높이는 같다.
        let date = LabelText.stampRect(renderSize: renderSize, capturedAt: .now)
        let bottom = floor(date.minY - width * LabelLayout.stackGapFraction)
        let limit = CGSize(width: floor(width * (1 - 2 * LabelLayout.paddingFraction)) - 2 * padX,
                           height: bottom - 2 * padY)
        guard limit.width > 0, limit.height > 0 else { return nil }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let line = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: UIColor.white, .paragraphStyle: paragraph,
        ])
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let bounds = line.boundingRect(with: limit, options: options, context: nil)
        let size = CGSize(width: min(limit.width, ceil(bounds.width)) + 2 * padX,
                          height: min(limit.height, ceil(bounds.height)) + 2 * padY)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bitmap = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIColor.black.withAlphaComponent(0.6).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: padY).fill()
            line.draw(with: rect.insetBy(dx: padX, dy: padY), options: options, context: nil)
        }
        guard let image = bitmap.cgImage else { return nil }
        self.image = image
        self.frame = CGRect(x: floor((width - size.width) / 2), y: bottom - size.height,
                            width: size.width, height: size.height)
    }
}
