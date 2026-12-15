import CoreGraphics
import Foundation
import SwiftUI

/// 라이브 포토카드 합본의 칸 모양. 칸 번호는 읽는 순서이고 사진 순서와 같다.
/// 모양만 정해 두고 칸 크기는 사진 비율로 계산한다(`PrintLayoutGeometry`). 사진은 3장이나 4장이다.
public enum PrintLayoutShape: String, CaseIterable, Sendable {
    case threeRows, oneOverTwo, twoOverOne, oneBesideTwo, twoBesideOne, threeColumns
    case fourRows, grid, oneOverThree, threeOverOne, oneBesideThree, threeBesideOne, twoColumnsOfTwo, fourColumns

    /// 장수별 목록. 점수가 같으면 이 순서를 따른다.
    static func shapes(count: Int) -> [Self] {
        switch count {
        case 3: [.threeRows, .oneOverTwo, .twoOverOne, .oneBesideTwo, .twoBesideOne, .threeColumns]
        case 4: [.fourRows, .grid, .oneOverThree, .threeOverOne, .oneBesideThree, .threeBesideOne,
                 .twoColumnsOfTwo, .fourColumns]
        default: []
        }
    }

    var count: Int { node.photoCount }

    /// 접근성 이름. 화면에는 그림만 보인다.
    var title: LocalizedStringKey {
        switch self {
        case .threeRows: "세 줄"
        case .oneOverTwo: "위 하나 아래 둘"
        case .twoOverOne: "위 둘 아래 하나"
        case .oneBesideTwo: "왼쪽 하나 오른쪽 둘"
        case .twoBesideOne: "왼쪽 둘 오른쪽 하나"
        case .threeColumns: "세 칸"
        case .fourRows: "네 줄"
        case .grid: "위 둘 아래 둘"
        case .oneOverThree: "위 하나 아래 셋"
        case .threeOverOne: "위 셋 아래 하나"
        case .oneBesideThree: "왼쪽 하나 오른쪽 셋"
        case .threeBesideOne: "왼쪽 셋 오른쪽 하나"
        case .twoColumnsOfTwo: "왼쪽 둘 오른쪽 둘"
        case .fourColumns: "네 칸"
        }
    }

    /// `/` 는 위아래로 쌓기(너비가 같다), `|` 는 나란히(높이가 같다).
    var node: PrintLayoutNode {
        switch self {
        case .threeRows: .stack([.photo(0), .photo(1), .photo(2)])
        case .oneOverTwo: .stack([.photo(0), .row([.photo(1), .photo(2)])])
        case .twoOverOne: .stack([.row([.photo(0), .photo(1)]), .photo(2)])
        case .oneBesideTwo: .row([.photo(0), .stack([.photo(1), .photo(2)])])
        case .twoBesideOne: .row([.stack([.photo(0), .photo(1)]), .photo(2)])
        case .threeColumns: .row([.photo(0), .photo(1), .photo(2)])
        case .fourRows: .stack([.photo(0), .photo(1), .photo(2), .photo(3)])
        // 위 둘 아래 둘은 줄마다 높이가 같고, 왼쪽 둘 오른쪽 둘은 열마다 너비가 같다.
        case .grid: .stack([.row([.photo(0), .photo(1)]), .row([.photo(2), .photo(3)])])
        case .oneOverThree: .stack([.photo(0), .row([.photo(1), .photo(2), .photo(3)])])
        case .threeOverOne: .stack([.row([.photo(0), .photo(1), .photo(2)]), .photo(3)])
        case .oneBesideThree: .row([.photo(0), .stack([.photo(1), .photo(2), .photo(3)])])
        case .threeBesideOne: .row([.stack([.photo(0), .photo(1), .photo(2)]), .photo(3)])
        case .twoColumnsOfTwo: .row([.stack([.photo(0), .photo(1)]), .stack([.photo(2), .photo(3)])])
        case .fourColumns: .row([.photo(0), .photo(1), .photo(2), .photo(3)])
        }
    }
}

indirect enum PrintLayoutNode: Equatable, Sendable {
    case photo(Int)
    case stack([PrintLayoutNode])
    case row([PrintLayoutNode])

    var photoCount: Int {
        switch self {
        case .photo: 1
        case let .stack(children), let .row(children): children.reduce(0) { $0 + $1.photoCount }
        }
    }
}

/// 채우기는 칸을 사진으로 꽉 채우고, 전체 보기는 사진을 자르지 않는다.
public enum PrintLayoutStyle: String, CaseIterable, Sendable {
    case fill, whole
}

struct PrintLayout: Equatable, Sendable {
    var shape: PrintLayoutShape = .threeRows
    var style: PrintLayoutStyle = .fill
    /// 사용자가 모양을 직접 골랐는지. 장수가 같으면 직접 고른 모양을 유지한다.
    var isManual = false
}

/// 합본의 칸 사각형을 계산하는 유일한 함수. 정지 렌더, 움직이는 인화, 미리보기의 칸 터치 영역,
/// 배치 후보 썸네일이 모두 이 값을 쓴다. 좌표는 출력 픽셀이고 왼쪽 위가 원점이다.
enum PrintLayoutGeometry {
    static let gutter: CGFloat = 14
    /// 표지가 없을 때 가장자리 종이.
    static let margin: CGFloat = 40
    /// 배치 탭에 보이는 최소 넓이.
    static let minimumCoverage = 0.40

    struct Score: Equatable, Sendable {
        /// 넓이 × 균형^0.25.
        let value: Double
        /// 전체 보기에서 사진이 차지하는 넓이 ÷ 영역 넓이.
        let coverage: Double
        /// 가장 작은 칸 넓이 ÷ 가장 큰 칸 넓이.
        let balance: Double
    }

    struct Candidate: Equatable, Sendable {
        let shape: PrintLayoutShape
        let score: Score
    }

    /// 사진이 놓이는 영역. 표지가 있으면 표지의 사진 영역, 없으면 가장자리 40픽셀 안쪽이다.
    static func area(format: FilmStillFormat, paper: PrintPaper) -> CGRect {
        let cover = PrintCoverGeometry(format: format, paper: paper)
        return paper == .none ? cover.canvas.insetBy(dx: margin, dy: margin) : cover.photo
    }

    /// 칸 사각형. 칸 사이는 `gutter` 이고 반올림은 마지막에 한 번만 한다.
    static func rects(_ shape: PrintLayoutShape, aspects: [CGFloat], area: CGRect,
                      style: PrintLayoutStyle, gutter: CGFloat = gutter) -> [CGRect] {
        guard let fit = fitRects(shape, aspects: aspects, area: area, gutter: gutter) else { return [] }
        let exact: [CGRect]
        switch style {
        case .whole:
            exact = fit
        case .fill:
            var out = Array(repeating: CGRect.zero, count: aspects.count)
            split(shape.node, in: area, fractions: fractions(shape.node, fit: fit), gutter: gutter, into: &out)
            exact = out
        }
        return exact.map(rounded)
    }

    static func score(_ shape: PrintLayoutShape, aspects: [CGFloat], area: CGRect,
                      gutter: CGFloat = gutter) -> Score? {
        guard let fit = fitRects(shape, aspects: aspects, area: area, gutter: gutter), area.width > 0, area.height > 0
        else { return nil }
        let areas = fit.map { Double($0.width * $0.height) }
        guard let smallest = areas.min(), let largest = areas.max(), largest > 0 else { return nil }
        let coverage = areas.reduce(0, +) / Double(area.width * area.height)
        let balance = smallest / largest
        return Score(value: coverage * pow(balance, 0.25), coverage: coverage, balance: balance)
    }

    /// 배치 탭의 후보. 넓이 0.40 이상만 점수 순서로 보이고, 2개 미만이면 점수 위 2개를 보인다.
    /// 첫 번째가 추천이다.
    static func candidates(aspects: [CGFloat], area: CGRect, gutter: CGFloat = gutter) -> [Candidate] {
        let order = PrintLayoutShape.shapes(count: aspects.count)
        let scored = order.compactMap { shape in
            score(shape, aspects: aspects, area: area, gutter: gutter).map { Candidate(shape: shape, score: $0) }
        }
        // 계산 오차로 순서가 흔들리지 않게 소수 셋째 자리에서 비교한다.
        let sorted = scored.enumerated().sorted { lhs, rhs in
            let left = (lhs.element.score.value * 1000).rounded()
            let right = (rhs.element.score.value * 1000).rounded()
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map(\.element)
        let shown = sorted.filter { $0.score.coverage >= minimumCoverage }
        return shown.count >= 2 ? shown : Array(sorted.prefix(2))
    }

    static func recommended(aspects: [CGFloat], area: CGRect) -> PrintLayoutShape? {
        candidates(aspects: aspects, area: area).first?.shape
    }

    // MARK: - 사진 비율 그대로의 배치

    /// 칸마다 자기 사진의 비율을 정확히 갖는 덩어리를 영역에 들어가는 가장 큰 크기로 키워 가운데에 둔다.
    static func fitRects(_ shape: PrintLayoutShape, aspects: [CGFloat], area: CGRect,
                         gutter: CGFloat = gutter) -> [CGRect]? {
        guard aspects.count == shape.count, aspects.allSatisfy({ $0.isFinite && $0 > 0 }),
              area.width > 0, area.height > 0 else { return nil }
        let node = shape.node
        let size = span(node, aspects: aspects, gutter: gutter)
        // 너비 = α·높이 + β. 높이를 영역에 맞춰 보고, 넘치면 너비에 맞춘다.
        var height = area.height
        var width = size.alpha * height + size.beta
        if width > area.width {
            width = area.width
            height = (width - size.beta) / size.alpha
        }
        guard width > 0, height > 0 else { return nil }
        var out = Array(repeating: CGRect.zero, count: aspects.count)
        place(node, in: CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height),
              aspects: aspects, gutter: gutter, into: &out)
        return out
    }

    /// 덩어리의 너비를 높이의 일차식 `α·h + β` 로 나타낸다. 칸 사이 때문에 β가 생긴다.
    private static func span(_ node: PrintLayoutNode, aspects: [CGFloat], gutter: CGFloat) -> (alpha: CGFloat, beta: CGFloat) {
        switch node {
        case let .photo(index):
            return (aspects[index], 0)
        case let .row(children):
            let parts = children.map { span($0, aspects: aspects, gutter: gutter) }
            return (parts.reduce(0) { $0 + $1.alpha },
                    parts.reduce(0) { $0 + $1.beta } + gutter * CGFloat(children.count - 1))
        case let .stack(children):
            // 높이 = Σ (w − βᵢ)/αᵢ + 칸 사이. w에 대해 풀면 다시 일차식이다.
            let parts = children.map { span($0, aspects: aspects, gutter: gutter) }
            let inverse = parts.reduce(0) { $0 + 1 / $1.alpha }
            let offset = parts.reduce(0) { $0 + $1.beta / $1.alpha }
            let alpha = 1 / inverse
            return (alpha, (offset - gutter * CGFloat(children.count - 1)) * alpha)
        }
    }

    private static func place(_ node: PrintLayoutNode, in box: CGRect, aspects: [CGFloat], gutter: CGFloat,
                              into out: inout [CGRect]) {
        switch node {
        case let .photo(index):
            out[index] = box
        case let .row(children):
            var x = box.minX
            for child in children {
                let part = span(child, aspects: aspects, gutter: gutter)
                let width = part.alpha * box.height + part.beta
                place(child, in: CGRect(x: x, y: box.minY, width: width, height: box.height),
                      aspects: aspects, gutter: gutter, into: &out)
                x += width + gutter
            }
        case let .stack(children):
            var y = box.minY
            for child in children {
                let part = span(child, aspects: aspects, gutter: gutter)
                let height = (box.width - part.beta) / part.alpha
                place(child, in: CGRect(x: box.minX, y: y, width: box.width, height: height),
                      aspects: aspects, gutter: gutter, into: &out)
                y += height + gutter
            }
        }
    }

    // MARK: - 채우기

    /// 전체 보기 배치에서 각 갈래가 차지하는 몫. 이 몫 그대로 영역을 나누면 모든 칸이 같은 비율만큼 늘어난다.
    private static func fractions(_ node: PrintLayoutNode, fit: [CGRect]) -> [[CGFloat]] {
        switch node {
        case .photo:
            return []
        case let .row(children), let .stack(children):
            let isRow = if case .row = node { true } else { false }
            let sizes = children.map { child -> CGFloat in
                let box = bounds(child, fit: fit)
                return isRow ? box.width : box.height
            }
            let total = sizes.reduce(0, +)
            let own = sizes.map { total > 0 ? $0 / total : 1 / CGFloat(sizes.count) }
            return [own] + children.flatMap { fractions($0, fit: fit) }
        }
    }

    private static func bounds(_ node: PrintLayoutNode, fit: [CGRect]) -> CGRect {
        switch node {
        case let .photo(index): fit[index]
        case let .row(children), let .stack(children):
            children.map { bounds($0, fit: fit) }.reduce(CGRect.null) { $0.union($1) }
        }
    }

    private static func split(_ node: PrintLayoutNode, in box: CGRect, fractions: [[CGFloat]], gutter: CGFloat,
                              into out: inout [CGRect]) {
        var remaining = fractions
        split(node, in: box, remaining: &remaining, gutter: gutter, into: &out)
    }

    private static func split(_ node: PrintLayoutNode, in box: CGRect, remaining: inout [[CGFloat]],
                              gutter: CGFloat, into out: inout [CGRect]) {
        switch node {
        case let .photo(index):
            out[index] = box
        case let .row(children):
            let own = remaining.removeFirst()
            let available = box.width - gutter * CGFloat(children.count - 1)
            var x = box.minX
            for (child, fraction) in zip(children, own) {
                let width = available * fraction
                split(child, in: CGRect(x: x, y: box.minY, width: width, height: box.height),
                      remaining: &remaining, gutter: gutter, into: &out)
                x += width + gutter
            }
        case let .stack(children):
            let own = remaining.removeFirst()
            let available = box.height - gutter * CGFloat(children.count - 1)
            var y = box.minY
            for (child, fraction) in zip(children, own) {
                let height = available * fraction
                split(child, in: CGRect(x: box.minX, y: y, width: box.width, height: height),
                      remaining: &remaining, gutter: gutter, into: &out)
                y += height + gutter
            }
        }
    }

    /// 네 변을 따로 반올림한다. 칸 사이가 정수 14픽셀이라 반올림 뒤에도 13·15로 흔들리지 않는다.
    private static func rounded(_ rect: CGRect) -> CGRect {
        let minX = rect.minX.rounded(), minY = rect.minY.rounded()
        return CGRect(x: minX, y: minY, width: rect.maxX.rounded() - minX, height: rect.maxY.rounded() - minY)
    }
}

/// 합본의 칸 안에서 사진을 확대하고 두 축으로 옮긴다(`위치 조정`).
/// 사진 ID에 붙어 순서·배치를 바꿔도 유지된다. 칸은 항상 사진으로 꽉 찬다 — 1배보다 작게 줄이거나
/// 넘치는 양보다 멀리 밀 수 없다.
public struct PrintCellFraming: Equatable, Sendable {
    static let zoomRange: ClosedRange<Double> = 1...4

    /// 1배는 칸을 꽉 채운 상태다.
    var zoom: Double = 1
    /// 넘치는 만큼에서 0은 왼쪽(위), 1은 오른쪽(아래) 끝을 남긴다.
    var x: Double = 0.5
    var y: Double = 0.5

    var isCentered: Bool { self == Self() }

    var isValid: Bool {
        zoom.isFinite && x.isFinite && y.isFinite && Self.zoomRange.contains(zoom)
            && (0...1).contains(x) && (0...1).contains(y)
    }

    func clamped() -> Self {
        func unit(_ value: Double, _ fallback: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : fallback }
        return Self(zoom: zoom.isFinite ? min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound) : 1,
                    x: unit(x, 0.5), y: unit(y, 0.5))
    }

    /// 칸에 놓인 사진의 크기(출력 픽셀)와 넘치는 양.
    func overflow(source: CGSize, cell: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return .zero }
        let scale = max(cell.width / source.width, cell.height / source.height) * CGFloat(zoom)
        return CGSize(width: max(0, source.width * scale - cell.width), height: max(0, source.height * scale - cell.height))
    }

    /// Core Image 좌표(좌하단 원점)의 칸에 사진을 놓는 변환. 1배·가운데는 기존 합본과 같은 식이다.
    func transform(from source: CGRect, to cell: CGRect) -> CGAffineTransform {
        let scale = max(cell.width / source.width, cell.height / source.height) * CGFloat(zoom)
        let overflowX = source.width * scale - cell.width
        let overflowY = source.height * scale - cell.height
        return CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: cell.midX - source.midX * scale - overflowX * CGFloat(x - 0.5),
            ty: cell.minY - source.minY * scale - overflowY * CGFloat(1 - y)
        )
    }

    /// 손가락 이동(출력 픽셀)만큼 사진을 옮긴다. 오른쪽으로 밀면 왼쪽이 더 보인다.
    func moved(by translation: CGSize, source: CGSize, cell: CGSize) -> Self {
        let extra = overflow(source: source, cell: cell)
        var result = self
        if extra.width > 0.5, translation.width.isFinite { result.x = x - Double(translation.width / extra.width) }
        if extra.height > 0.5, translation.height.isFinite { result.y = y - Double(translation.height / extra.height) }
        return result.clamped()
    }

    func zoomed(by factor: CGFloat) -> Self {
        guard factor.isFinite, factor > 0 else { return self }
        var result = self
        result.zoom = zoom * Double(factor)
        return result.clamped()
    }
}
