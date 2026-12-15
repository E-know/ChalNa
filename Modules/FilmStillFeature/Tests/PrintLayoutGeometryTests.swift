import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

struct PrintLayoutGeometryTests {
    private static let landscape: CGFloat = 4.0 / 3
    private static let portrait: CGFloat = 3.0 / 4
    private static let tall: CGFloat = 9.0 / 16

    /// 스펙 "배치 예시" 표. 추천이 맨 앞이고, (모양, 점수×100, 넓이×100) 순서다.
    struct Example: Sendable, CustomTestStringConvertible {
        let aspects: [CGFloat]
        let format: FilmStillFormat
        let shown: [(PrintLayoutShape, Int, Int)]
        var testDescription: String { "\(format) \(aspects.map { $0 > 1 ? "가로" : "세로" })" }
    }

    static let examples: [Example] = {
        let L = landscape, P = portrait, T = tall
        return [
            Example(aspects: [L, L, L], format: .story,
                    shown: [(.threeRows, 79, 79), (.oneOverTwo, 43, 61), (.twoOverOne, 43, 61)]),
            Example(aspects: [L, L, L], format: .feed,
                    shown: [(.oneOverTwo, 62, 88), (.twoOverOne, 62, 88), (.threeRows, 54, 54)]),
            Example(aspects: [P, P, P], format: .story,
                    shown: [(.oneOverTwo, 64, 91), (.twoOverOne, 64, 91), (.threeRows, 45, 45),
                            (.oneBesideTwo, 33, 47), (.twoBesideOne, 33, 47)]),
            Example(aspects: [P, P, P], format: .feed,
                    shown: [(.oneBesideTwo, 48, 68), (.twoBesideOne, 48, 68), (.oneOverTwo, 43, 62), (.twoOverOne, 43, 62)]),
            Example(aspects: [L, P, P], format: .story,
                    shown: [(.oneOverTwo, 62, 76), (.twoOverOne, 58, 98), (.threeRows, 45, 52), (.twoBesideOne, 30, 43)]),
            Example(aspects: [L, P, P], format: .feed,
                    shown: [(.oneOverTwo, 71, 88), (.twoBesideOne, 43, 62), (.twoOverOne, 41, 69), (.oneBesideTwo, 27, 45)]),
            Example(aspects: [P, L, P], format: .story,
                    shown: [(.oneOverTwo, 58, 98), (.twoOverOne, 58, 98), (.threeRows, 45, 52),
                            (.oneBesideTwo, 30, 43), (.twoBesideOne, 30, 43)]),
            Example(aspects: [P, L, P], format: .feed,
                    shown: [(.oneBesideTwo, 43, 62), (.twoBesideOne, 43, 62), (.oneOverTwo, 41, 69), (.twoOverOne, 41, 69)]),
            Example(aspects: [L, L, P], format: .story,
                    shown: [(.twoOverOne, 56, 92), (.threeRows, 55, 63), (.oneOverTwo, 45, 66)]),
            Example(aspects: [L, L, P], format: .feed,
                    shown: [(.oneOverTwo, 66, 96), (.twoOverOne, 44, 73), (.twoBesideOne, 44, 54),
                            (.threeRows, 37, 43), (.oneBesideTwo, 25, 42)]),
            Example(aspects: [L, P, L], format: .story,
                    shown: [(.threeRows, 55, 63), (.oneOverTwo, 45, 66), (.twoOverOne, 45, 66)]),
            Example(aspects: [L, P, L], format: .feed,
                    shown: [(.oneOverTwo, 66, 96), (.twoOverOne, 66, 96), (.threeRows, 37, 43),
                            (.oneBesideTwo, 25, 42), (.twoBesideOne, 25, 42)]),
            Example(aspects: [T, T, T], format: .story,
                    shown: [(.oneOverTwo, 48, 68), (.twoOverOne, 48, 68), (.oneBesideTwo, 44, 63), (.twoBesideOne, 44, 63)]),
            Example(aspects: [T, T, T], format: .feed,
                    shown: [(.oneBesideTwo, 64, 91), (.twoBesideOne, 64, 91), (.threeColumns, 44, 44),
                            (.oneOverTwo, 32, 47), (.twoOverOne, 32, 47)]),
            // 네 장. 위 둘 아래 둘과 왼쪽 둘 오른쪽 둘은 같은 비율이면 칸이 같고 읽는 순서만 다르다.
            Example(aspects: [L, L, L, L], format: .story,
                    shown: [(.fourRows, 59, 59), (.oneOverThree, 31, 54), (.threeOverOne, 31, 54)]),
            Example(aspects: [L, L, L, L], format: .feed,
                    shown: [(.grid, 57, 57), (.twoColumnsOfTwo, 57, 57), (.oneOverThree, 44, 78), (.threeOverOne, 44, 78),
                            (.oneBesideThree, 24, 43), (.threeBesideOne, 24, 43)]),
            Example(aspects: [P, P, P, P], format: .story,
                    shown: [(.grid, 70, 70), (.twoColumnsOfTwo, 70, 70), (.oneOverThree, 54, 95), (.threeOverOne, 54, 95),
                            (.oneBesideThree, 30, 53), (.threeBesideOne, 30, 53)]),
            Example(aspects: [P, P, P, P], format: .feed,
                    shown: [(.grid, 93, 93), (.twoColumnsOfTwo, 93, 93), (.oneBesideThree, 44, 77),
                            (.threeBesideOne, 44, 77), (.oneOverThree, 40, 70), (.threeOverOne, 40, 70)]),
            Example(aspects: [L, P, L, P], format: .story,
                    shown: [(.twoColumnsOfTwo, 48, 55), (.grid, 44, 51), (.threeOverOne, 40, 87), (.fourRows, 37, 42),
                            (.oneOverThree, 34, 59), (.threeBesideOne, 28, 48)]),
            Example(aspects: [L, P, L, P], format: .feed,
                    shown: [(.twoColumnsOfTwo, 69, 80), (.grid, 64, 73), (.oneOverThree, 50, 85),
                            (.threeBesideOne, 41, 69), (.threeOverOne, 35, 76), (.oneBesideThree, 22, 47)]),
            Example(aspects: [L, L, P, P], format: .story,
                    shown: [(.grid, 48, 55), (.twoColumnsOfTwo, 44, 51), (.threeOverOne, 40, 87), (.fourRows, 37, 42),
                            (.oneOverThree, 34, 59), (.threeBesideOne, 28, 48)]),
            Example(aspects: [L, L, P, P], format: .feed,
                    shown: [(.grid, 69, 80), (.twoColumnsOfTwo, 64, 73), (.oneOverThree, 50, 85),
                            (.threeBesideOne, 41, 69), (.threeOverOne, 35, 76), (.oneBesideThree, 22, 47)]),
        ]
    }()

    @Test(arguments: examples)
    func candidatesReproduceTheSpecTable(_ example: Example) {
        let area = PrintLayoutGeometry.area(format: example.format, paper: .none)
        let candidates = PrintLayoutGeometry.candidates(aspects: example.aspects, area: area)
        #expect(candidates.map(\.shape) == example.shown.map(\.0))
        for (candidate, expected) in zip(candidates, example.shown) {
            #expect(abs(candidate.score.value * 100 - Double(expected.1)) <= 1, "\(candidate.shape) score")
            #expect(abs(candidate.score.coverage * 100 - Double(expected.2)) <= 1, "\(candidate.shape) coverage")
        }
        #expect(PrintLayoutGeometry.recommended(aspects: example.aspects, area: area) == example.shown[0].0)
    }

    @Test func threePortraitStoryPhotosRecommendOneOverTwoAboveNinetyPercent() throws {
        let area = PrintLayoutGeometry.area(format: .story, paper: .none)
        let aspects = [Self.portrait, Self.portrait, Self.portrait]
        let best = try #require(PrintLayoutGeometry.candidates(aspects: aspects, area: area).first)
        #expect(best.shape == .oneOverTwo && best.score.coverage >= 0.90)
        let rows = PrintLayoutGeometry.score(.threeRows, aspects: aspects, area: area)
        #expect(abs((rows?.coverage ?? 0) - 0.45) < 0.01)
    }

    @Test func areasMatchTheCoverAndPlainPaper() {
        #expect(PrintLayoutGeometry.area(format: .story, paper: .none) == CGRect(x: 40, y: 40, width: 1000, height: 1840))
        #expect(PrintLayoutGeometry.area(format: .feed, paper: .none) == CGRect(x: 40, y: 40, width: 1000, height: 1270))
        #expect(PrintLayoutGeometry.area(format: .story, paper: .white) == CGRect(x: 54, y: 54, width: 972, height: 1684))
        #expect(PrintLayoutGeometry.area(format: .feed, paper: .palette) == CGRect(x: 54, y: 54, width: 972, height: 1114))
    }

    @Test func wholeKeepsEveryPhotoAspectCentersTheBlockAndKeepsGutters() {
        let mixes: [[CGFloat]] = [[Self.portrait, Self.landscape, Self.portrait], [3, Self.tall, 1], [1, 1, 1],
                                  [Self.landscape, Self.portrait, Self.landscape, Self.portrait],
                                  [3, Self.tall, 1, Self.landscape], [1, 1, 1, 1]]
        for format in FilmStillFormat.allCases {
            for paper in [PrintPaper.none, .white] {
                let area = PrintLayoutGeometry.area(format: format, paper: paper)
                for aspects in mixes {
                    for shape in PrintLayoutShape.shapes(count: aspects.count) {
                        let rects = PrintLayoutGeometry.rects(shape, aspects: aspects, area: area, style: .whole)
                        #expect(rects.count == aspects.count)
                        for (rect, aspect) in zip(rects, aspects) {
                            #expect(rect.integral == rect)
                            // 칸 비율 = 사진 비율(오차 1픽셀).
                            #expect(abs(rect.width - rect.height * aspect) <= 1 + aspect, "\(shape) \(aspects)")
                            #expect(area.insetBy(dx: -0.5, dy: -0.5).contains(rect))
                        }
                        let block = rects.reduce(CGRect.null) { $0.union($1) }
                        #expect(abs(block.midX - area.midX) <= 1 && abs(block.midY - area.midY) <= 1)
                        #expect(abs(block.width - area.width) <= 1 || abs(block.height - area.height) <= 1)
                        expectGutters(rects)
                    }
                }
            }
        }
    }

    @Test func fillCoversTheAreaAndCropsEveryCellByTheSameRatio() {
        let mixes: [[CGFloat]] = [[Self.landscape, Self.portrait, Self.portrait],
                                  [Self.portrait, Self.landscape, Self.portrait], [3, Self.tall, 1],
                                  [Self.landscape, Self.portrait, Self.portrait, Self.landscape],
                                  [Self.portrait, Self.portrait, Self.portrait, Self.portrait], [3, Self.tall, 1, 2]]
        for format in FilmStillFormat.allCases {
            let area = PrintLayoutGeometry.area(format: format, paper: .none)
            for aspects in mixes {
                for shape in PrintLayoutShape.shapes(count: aspects.count) {
                    let rects = PrintLayoutGeometry.rects(shape, aspects: aspects, area: area, style: .fill)
                    let block = rects.reduce(CGRect.null) { $0.union($1) }
                    #expect(block == area, "\(shape) \(aspects)")
                    expectGutters(rects)
                    // 칸 비율 ÷ 사진 비율이 모든 칸에서 거의 같다. 칸 사이 14픽셀은 늘리지 않으므로
                    // 칸이 작은 극단적인 조합에서 몇 % 차이가 난다. 네 장은 한 열에 칸 사이가 두 번이라 조금 더 크다.
                    let stretch = zip(rects, aspects).map { $0.width / $0.height / $1 }
                    let low = stretch.min() ?? 0, high = stretch.max() ?? 0
                    let ordinary = aspects.allSatisfy { $0 == Self.landscape || $0 == Self.portrait }
                    let limit = aspects.count == 4 ? (ordinary ? 1.035 : 1.10) : (ordinary ? 1.02 : 1.05)
                    #expect(high / low < limit, "\(shape) \(aspects) \(stretch)")
                }
            }
        }
    }

    @Test func fillWithMatchingAspectsIsTheCurrentStrip() {
        for format in FilmStillFormat.allCases {
            for paper in PrintPaper.allCases {
                let strip = FilmStripGeometry(format: format, paper: paper, count: 3)
                let area = PrintLayoutGeometry.area(format: format, paper: paper)
                for aspect: CGFloat in [Self.landscape, Self.portrait, 1] {
                    let rects = PrintLayoutGeometry.rects(.threeRows, aspects: Array(repeating: aspect, count: 3),
                                                          area: area, style: .fill)
                    #expect(rects == (0..<3).map(strip.rect(for:)), "\(format) \(paper)")
                }
            }
        }
    }

    @Test func extremePanoramasStillShowTwoCandidates() {
        let area = PrintLayoutGeometry.area(format: .story, paper: .none)
        let candidates = PrintLayoutGeometry.candidates(aspects: [6, 6, 6], area: area)
        #expect(candidates.count >= 2)
        let flat = PrintLayoutGeometry.candidates(aspects: [12, 0.2, 12], area: area)
        #expect(flat.count >= 2)
        #expect(PrintLayoutGeometry.candidates(aspects: [1, 1], area: area).isEmpty)
        #expect(PrintLayoutGeometry.candidates(aspects: [1, 1, 1, 1, 1], area: area).isEmpty)
        #expect(PrintLayoutGeometry.candidates(aspects: [6, 6, 6, 6], area: area).count >= 2)
        #expect(PrintLayoutGeometry.rects(.grid, aspects: [1, .nan, 1, 1], area: area, style: .fill).isEmpty)
        #expect(PrintLayoutGeometry.rects(.threeRows, aspects: [1, 1], area: area, style: .fill).isEmpty)
        #expect(PrintLayoutGeometry.rects(.grid, aspects: [1, 1, 1], area: area, style: .fill).isEmpty)
    }

    @Test func defaultCellFramingIsTheCurrentCenteredStripTransform() {
        let source = CGRect(x: 0, y: 0, width: 400, height: 300)
        let cell = CGRect(x: 40, y: 700, width: 1000, height: 604)
        let transform = PrintCellFraming().transform(from: source, to: cell)
        let scale = max(cell.width / source.width, cell.height / source.height)
        let overflowY = source.height * scale - cell.height
        let old = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                    tx: cell.midX - source.midX * scale, ty: cell.minY - overflowY * 0.5)
        #expect(transform == old)
        let placed = source.applying(transform)
        #expect(placed.contains(cell) && abs(placed.midX - cell.midX) < 0.001)
    }

    @Test func zoomAndMoveStayInsideTheCell() {
        let source = CGSize(width: 300, height: 400)
        let cell = CGSize(width: 500, height: 500)
        let framing = PrintCellFraming().zoomed(by: 2)
        #expect(framing.zoom == 2)
        #expect(PrintCellFraming().zoomed(by: 10).zoom == 4 && PrintCellFraming().zoomed(by: 0.1).zoom == 1)
        #expect(PrintCellFraming().zoomed(by: .nan) == PrintCellFraming())
        let extra = framing.overflow(source: source, cell: cell)
        #expect(extra.width == 500 && abs(extra.height - 833.333) < 0.01)
        // 오른쪽으로 끝까지 밀면 왼쪽 끝이 보인다.
        let left = framing.moved(by: CGSize(width: 10_000, height: 0), source: source, cell: cell)
        #expect(left.x == 0 && left.y == 0.5)
        let bottom = framing.moved(by: CGSize(width: 0, height: -10_000), source: source, cell: cell)
        #expect(bottom.y == 1)
        // 1배에서 넘치지 않는 축은 움직이지 않는다.
        let still = PrintCellFraming().moved(by: CGSize(width: 300, height: 0), source: source, cell: CGSize(width: 300, height: 400))
        #expect(still == PrintCellFraming())
        for framing in [left, bottom, PrintCellFraming(zoom: 4, x: 1, y: 0)] {
            let rect = CGRect(x: 0, y: 0, width: 1000, height: 1000)
            let placed = CGRect(origin: .zero, size: source).applying(framing.transform(from: CGRect(origin: .zero, size: source), to: rect))
            #expect(placed.insetBy(dx: -0.001, dy: -0.001).contains(rect))
        }
        // 칸은 항상 꽉 찬다. 1배보다 작게 줄이지 못하고, 4배까지 키운다(`위치 조정`).
        #expect(PrintCellFraming(zoom: 4).isValid && !PrintCellFraming(zoom: 4.5).isValid)
        #expect(PrintCellFraming(zoom: 4.5).clamped().zoom == 4 && PrintCellFraming(zoom: 0.5).clamped().zoom == 1)
        #expect(!PrintCellFraming(x: .nan).isValid && PrintCellFraming(x: .nan).clamped().x == 0.5)
    }

    /// 스펙의 배치 예시를 실제 `PrintLayoutGeometry` 로 그린 견본(SVG)과 점수 표.
    /// `LAYOUT_SHEET_DIR`(테스트 실행 시 `TEST_RUNNER_LAYOUT_SHEET_DIR`)을 주면 그 폴더에 쓴다.
    /// `scripts/print-layout-sheet.sh` 가 이 테스트를 돌려 스펙 옆 견본을 다시 만든다.
    @Test func sheetDrawsEveryExampleWithTheRealGeometry() throws {
        let scale: CGFloat = 0.13
        let colors = ["#913A2C", "#4F6D7A", "#C7A15A", "#6B7F4E"]
        let rowHeight: CGFloat = 1920 * scale + 46
        var svg: [String] = []
        var table = ["| 형식 | 사진 | 후보(점수×100, 넓이%) |", "| --- | --- | --- |"]
        var y: CGFloat = 60
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        }
        func names(_ aspects: [CGFloat]) -> String {
            aspects.map { $0 > 1 ? "가로" : ($0 < 0.6 ? "세로(9:16)" : "세로") }.joined(separator: "·")
        }
        for example in Self.examples {
            let area = PrintLayoutGeometry.area(format: example.format, paper: .none)
            let candidates = PrintLayoutGeometry.candidates(aspects: example.aspects, area: area)
            let format = example.format == .story ? "스토리 9:16" : "피드 4:5"
            svg.append(##"<text x="20" y="\##(y + 18)" font-size="15" fill="#211F1C">\##(format) · \##(names(example.aspects))</text>"##)
            var x: CGFloat = 20
            for (rank, candidate) in candidates.enumerated() {
                let page = CGRect(x: x, y: y + 28, width: CGFloat(example.format.width) * scale,
                                  height: CGFloat(example.format.height) * scale)
                svg.append(##"<rect x="\##(page.minX)" y="\##(page.minY)" width="\##(page.width)" height="\##(page.height)" fill="#FFFFFF" stroke="#CFC9BE"/>"##)
                let rects = PrintLayoutGeometry.rects(candidate.shape, aspects: example.aspects, area: area, style: .whole)
                for (index, rect) in rects.enumerated() {
                    svg.append(##"<rect x="\##(page.minX + rect.minX * scale)" y="\##(page.minY + rect.minY * scale)" width="\##(rect.width * scale)" height="\##(rect.height * scale)" fill="\##(colors[index])"/>"##)
                }
                let label = "\(rank == 0 ? "추천 " : "")\(candidate.shape.rawValue) \(Int((candidate.score.value * 100).rounded())) (\(Int((candidate.score.coverage * 100).rounded()))%)"
                svg.append(##"<text x="\##(page.minX)" y="\##(page.maxY + 14)" font-size="10" fill="#655F58">\##(escape(label))</text>"##)
                x = page.maxX + 24
            }
            let row = candidates.map { "\($0.shape.rawValue) \(Int(($0.score.value * 100).rounded())) (\(Int(($0.score.coverage * 100).rounded()))%)" }
            table.append("| \(format) | \(names(example.aspects)) | \(row.joined(separator: ", ")) |")
            #expect(!candidates.isEmpty)
            y += rowHeight + 20
        }
        let width = 20 + 8 * (1080 * 0.13 + 24)
        let document = ##"<svg xmlns="http://www.w3.org/2000/svg" width="\##(Int(width))" height="\##(Int(y))" font-family="Apple SD Gothic Neo, sans-serif"><rect width="100%" height="100%" fill="#F8F6F0"/><text x="20" y="34" font-size="20" font-weight="700" fill="#211F1C">배치 후보 견본 — 전체 보기, 점수 순(넓이 × 균형^0.25), 표지 없음</text>"##
            + svg.joined() + "</svg>\n"
        #expect(document.contains("추천"))
        guard let folder = ProcessInfo.processInfo.environment["LAYOUT_SHEET_DIR"] else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(document.utf8).write(to: directory.appendingPathComponent("print-layout-sheet.svg"))
        try Data((table.joined(separator: "\n") + "\n").utf8).write(to: directory.appendingPathComponent("print-layout-scores.md"))
    }

    private func expectGutters(_ rects: [CGRect], sourceLocation: SourceLocation = #_sourceLocation) {
        // 이웃한 칸 사이는 정확히 14픽셀이다.
        for (i, a) in rects.enumerated() {
            for b in rects[(i + 1)...] {
                let overlapsX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                let overlapsY = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                #expect(overlapsX <= 0 || overlapsY <= 0, sourceLocation: sourceLocation)
                if overlapsY > 0, overlapsX < 0 {
                    #expect(-overlapsX >= 14, sourceLocation: sourceLocation)
                }
                if overlapsX > 0, overlapsY < 0 {
                    #expect(-overlapsY >= 14, sourceLocation: sourceLocation)
                }
            }
            let nearest = rects.enumerated().filter { $0.offset != i }.map { _, b -> CGFloat in
                let dx = max(b.minX - a.maxX, a.minX - b.maxX)
                let dy = max(b.minY - a.maxY, a.minY - b.maxY)
                return max(dx, dy)
            }.min()
            if let nearest { #expect(nearest == 14, sourceLocation: sourceLocation) }
        }
    }
}
