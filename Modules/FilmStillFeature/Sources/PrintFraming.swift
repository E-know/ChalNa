import CoreGraphics

/// 한 컷과 연작이 공유하는 사진별 구도. 비율·표지 변경 시 반대 축의 위치도 남겨 둔다.
public struct PrintFraming: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        case horizontal, vertical
    }

    public var fill: Bool
    public var horizontal: Double
    public var vertical: Double
    /// 채우기에서 1배는 사진 영역을 꽉 채운 상태다. `위치 조정` 화면에서 합본의 칸과 같은 범위로 키운다.
    public var zoom: Double

    public init(fill: Bool = false, horizontal: Double = 0.5, vertical: Double = 0.5, zoom: Double = 1) {
        self.fill = fill
        self.horizontal = horizontal
        self.vertical = vertical
        self.zoom = zoom
    }

    /// 채우기의 확대·위치. 합본의 칸 구도와 같은 타입이라 `위치 조정` 화면과 변환 식을 함께 쓴다.
    var crop: PrintCellFraming {
        get { PrintCellFraming(zoom: zoom, x: horizontal, y: vertical) }
        set {
            zoom = newValue.zoom
            horizontal = newValue.x
            vertical = newValue.y
        }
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
        !fill || crop.isValid
    }

    /// Core Image 좌표에서 사진으로 출력 영역을 채운 뒤 확대하고, 넘친 만큼 옮긴다.
    /// 좌상단이 위치 0이므로 좌하단 원점인 세로 축에서만 위치를 뒤집는다(`PrintCellFraming.transform`).
    /// 1배이고 사진과 영역의 비율이 같으면 자를 것이 없으므로 전체 보기와 같은 경로를 쓴다.
    func fillTransform(from source: CGRect, to canvas: CGRect) -> CGAffineTransform? {
        guard fill, source.width > 0, source.height > 0 else { return nil }
        if zoom == 1, axis(aspect: source.width / source.height, in: canvas) == nil { return nil }
        return crop.transform(from: source, to: canvas)
    }
}
