import CoreGraphics

/// 한 컷과 연작이 공유하는 사진별 구도. 비율·표지 변경 시 반대 축의 위치도 남겨 둔다.
public struct PrintFraming: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        case horizontal, vertical
    }

    public var fill: Bool
    public var horizontal: Double
    public var vertical: Double

    public init(fill: Bool = false, horizontal: Double = 0.5, vertical: Double = 0.5) {
        self.fill = fill
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// 종이 여백과 제목을 제외하고 실제 사진이 놓이는 영역으로 조절할 축을 결정한다.
    public func axis(aspect: CGFloat, format: FilmStillFormat, paper: PrintPaper) -> Axis? {
        axis(aspect: aspect, in: PrintCoverGeometry(format: format, paper: paper).photo)
    }

    private func axis(aspect: CGFloat, in canvas: CGRect) -> Axis? {
        let target = canvas.width / canvas.height
        guard fill, aspect.isFinite, aspect > 0, aspect != target else { return nil }
        return aspect > target ? .horizontal : .vertical
    }

    var isValid: Bool {
        !fill || (horizontal.isFinite && vertical.isFinite && (0...1).contains(horizontal) && (0...1).contains(vertical))
    }

    /// Core Image 좌표에서 사진의 한 축을 출력 영역과 맞춘 뒤, 넘친 축만 이동한다.
    /// 좌상단이 위치 0이므로 좌하단 원점인 세로 축에서만 위치를 뒤집는다.
    func fillTransform(from source: CGRect, to canvas: CGRect) -> CGAffineTransform? {
        guard let axis = axis(aspect: source.width / source.height, in: canvas) else { return nil }
        let scale: CGFloat
        let shiftX: CGFloat
        let shiftY: CGFloat
        switch axis {
        case .horizontal:
            scale = canvas.height / source.height
            shiftX = max(0, source.width * scale - canvas.width) * CGFloat(horizontal)
            shiftY = 0
        case .vertical:
            scale = canvas.width / source.width
            shiftX = 0
            shiftY = max(0, source.height * scale - canvas.height) * CGFloat(1 - vertical)
        }
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                 tx: canvas.minX - source.minX * scale - shiftX,
                                 ty: canvas.minY - source.minY * scale - shiftY)
    }
}
