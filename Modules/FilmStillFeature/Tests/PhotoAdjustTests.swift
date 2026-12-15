import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

/// `위치 조정` 화면의 기하와 편집기 연결. 화면이 그리는 사각형이 렌더러의 변환과 같아야 보이는 대로 저장된다.
@MainActor
@Suite(.serialized)
struct PhotoAdjustTests {
    // MARK: - 기하

    /// Core Image(좌하단 원점) 변환 결과를 창 좌상단 원점으로 옮겨 화면의 사각형과 견준다.
    @Test(arguments: [
        PrintCellFraming(), PrintCellFraming(zoom: 2, x: 0, y: 1), PrintCellFraming(zoom: 3.5, x: 0.8, y: 0.2),
        PrintCellFraming(zoom: 1, x: 1, y: 0),
    ])
    func screenRectMatchesRendererTransform(framing: PrintCellFraming) {
        for (source, cell) in [(CGSize(width: 1500, height: 1000), CGSize(width: 300, height: 400)),
                               (CGSize(width: 900, height: 1600), CGSize(width: 500, height: 250))] {
            let placed = CGRect(origin: .zero, size: source)
                .applying(framing.transform(from: CGRect(origin: .zero, size: source), to: CGRect(origin: .zero, size: cell)))
            let flipped = CGRect(x: placed.minX, y: cell.height - placed.maxY, width: placed.width, height: placed.height)
            let screen = PrintPhotoAdjust.photoRect(framing, aspect: source.width / source.height, window: cell)
            #expect(abs(screen.minX - flipped.minX) < 0.001 && abs(screen.minY - flipped.minY) < 0.001)
            #expect(abs(screen.width - flipped.width) < 0.001 && abs(screen.height - flipped.height) < 0.001)
            // 칸은 항상 사진으로 꽉 찬다.
            #expect(screen.insetBy(dx: -0.001, dy: -0.001).contains(CGRect(origin: .zero, size: cell)))
        }
    }

    @Test func windowFitsCellAspectInTheMiddle() {
        let tall = PrintPhotoAdjust.window(aspect: 0.5, in: CGSize(width: 300, height: 400))
        #expect(tall == CGRect(x: 50, y: 0, width: 200, height: 400))
        let wide = PrintPhotoAdjust.window(aspect: 3, in: CGSize(width: 300, height: 400))
        #expect(wide == CGRect(x: 0, y: 150, width: 300, height: 100))
        #expect(PrintPhotoAdjust.window(aspect: .nan, in: CGSize(width: 300, height: 400)) == .zero)
    }

    @Test func dragFollowsTheFingerAndStopsAtTheEdges() {
        let window = CGSize(width: 300, height: 300)
        let start = PrintCellFraming(zoom: 2)
        // 2배면 가로·세로로 300씩 넘친다. 오른쪽으로 60 밀면 사진도 60 움직인다.
        let moved = PrintPhotoAdjust.adjusted(start, translation: CGSize(width: 60, height: -30), magnification: 1,
                                              aspect: 1, window: window)
        let before = PrintPhotoAdjust.photoRect(start, aspect: 1, window: window)
        let after = PrintPhotoAdjust.photoRect(moved.framing, aspect: 1, window: window)
        #expect(abs(after.minX - before.minX - 60) < 0.001 && abs(after.minY - before.minY + 30) < 0.001)
        #expect(!moved.snap.any)
        // 넘치는 양보다 멀리 밀면 가장자리에서 멈춘다.
        let far = PrintPhotoAdjust.adjusted(start, translation: CGSize(width: 5_000, height: 5_000), magnification: 1,
                                            aspect: 1, window: window)
        #expect(far.framing.x == 0 && far.framing.y == 0)
        // 1배보다 작게 줄이지 않는다.
        let pinched = PrintPhotoAdjust.adjusted(start, translation: .zero, magnification: 0.1, aspect: 1, window: window)
        #expect(pinched.framing.zoom == 1)
        let spread = PrintPhotoAdjust.adjusted(start, translation: .zero, magnification: 10, aspect: 1, window: window)
        #expect(spread.framing.zoom == 4)
    }

    @Test func snapsToTheCenterOnlyNearIt() {
        let window = CGSize(width: 300, height: 300)
        let start = PrintCellFraming(zoom: 2, x: 0.2, y: 0.5)
        // x 0.2는 가운데에서 90 떨어져 있다. 85 밀면 5 남아 가운데에 붙는다.
        let near = PrintPhotoAdjust.adjusted(start, translation: CGSize(width: -85, height: 0), magnification: 1,
                                             aspect: 1, window: window)
        #expect(near.framing.x == 0.5 && near.snap.horizontal)
        // 세로는 처음부터 가운데라 붙어 있다.
        #expect(near.snap.vertical)
        // 계속 밀면 떨어진다 — 시작 구도에 누적 이동을 새로 더하므로 붙은 위치가 쌓이지 않는다.
        let past = PrintPhotoAdjust.adjusted(start, translation: CGSize(width: -110, height: 0), magnification: 1,
                                             aspect: 1, window: window)
        #expect(past.framing.x > 0.5 && !past.snap.horizontal)
        // 넘치지 않는 축은 붙을 것이 없다.
        let flat = PrintPhotoAdjust.adjusted(PrintCellFraming(), translation: .zero, magnification: 1,
                                             aspect: 2, window: CGSize(width: 200, height: 100))
        #expect(!flat.snap.any)
    }

    @Test func voiceOverNudgeMovesThePhotoThatWay() {
        let start = PrintCellFraming(zoom: 2)
        let window = CGSize(width: 300, height: 300)
        let left = PrintPhotoAdjust.nudged(start, dx: 0.1, dy: 0)
        #expect(PrintPhotoAdjust.photoRect(left, aspect: 1, window: window).minX
                < PrintPhotoAdjust.photoRect(start, aspect: 1, window: window).minX)
        let up = PrintPhotoAdjust.nudged(start, dx: 0, dy: 0.1)
        #expect(PrintPhotoAdjust.photoRect(up, aspect: 1, window: window).minY
                < PrintPhotoAdjust.photoRect(start, aspect: 1, window: window).minY)
        #expect(PrintPhotoAdjust.nudged(PrintCellFraming(x: 1), dx: 0.1, dy: 0).x == 1)
    }

    // MARK: - 한 컷의 채우기

    @Test func singleFillZoomUsesTheCellTransform() throws {
        let source = CGRect(x: 0, y: 0, width: 1600, height: 900)
        let canvas = CGRect(x: 40, y: 60, width: 1000, height: 1000)
        let framing = PrintFraming(fill: true, horizontal: 0.3, vertical: 0.8, zoom: 2.5)
        #expect(framing.fillTransform(from: source, to: canvas) == framing.crop.transform(from: source, to: canvas))
        // 1배의 예전 채우기와 같은 식이다.
        let plain = PrintFraming(fill: true, horizontal: 0.3)
        let transform = try #require(plain.fillTransform(from: source, to: canvas))
        let scale = canvas.height / source.height
        #expect(abs(transform.a - scale) < 0.0001)
        #expect(abs(transform.tx - (canvas.minX - (source.width * scale - canvas.width) * 0.3)) < 0.001)
        // 비율이 같으면 1배는 자를 것이 없어 전체 보기 경로를 쓰고, 키우면 자른다.
        let square = CGRect(x: 0, y: 0, width: 800, height: 800)
        #expect(PrintFraming(fill: true).fillTransform(from: square, to: canvas) == nil)
        #expect(PrintFraming(fill: true, zoom: 2).fillTransform(from: square, to: canvas) != nil)
        #expect(PrintFraming(fill: false, zoom: 2).fillTransform(from: square, to: canvas) == nil)
        #expect(!PrintFraming(fill: true, zoom: 5).isValid && PrintFraming(fill: false, zoom: 5).isValid)
    }

    // MARK: - 편집기

    private func photos(_ sizes: [(Int, Int)]) throws -> PrintPhotoSet {
        let images = try sizes.map { width, height in
            let context = try #require(CGContext(data: nil, width: width, height: height,
                                                bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(context.makeImage())
        }
        return try PrintPhotoSet(images: images, thumbnails: images.indices.map { Data([UInt8($0)]) })
    }

    private nonisolated static func source(_ photos: PrintPhotoSet,
                                           singles: LockIsolated<[PrintFraming]>) -> FilmStillSource {
        FilmStillSource(
            url: nil, photoID: photos.id, duration: { throw CocoaError(.featureUnsupported) },
            jpeg: { key, _, _, _, framing in
                singles.withValue { $0.append(framing) }
                return Data("single-\(key)-\(framing.zoom)".utf8)
            },
            stripJPEG: { strip, _, _, _ in Data("strip-\(strip.frames.map(\.cell.zoom))".utf8) },
            seriesJPEGs: { _, _, _, _, framings in framings.map { Data("series-\($0.zoom)".utf8) } },
            swatches: { _ in FilmPrint.allCases.map { _ in Data([7]) } },
            thumbnails: { _ in [] }
        )
    }

    @Test func stripCellOpensWithItsOwnCellAndKeepsTheAppliedFraming() async throws {
        let input = try photos([(16, 9), (9, 16), (12, 12)])
        let singles = LockIsolated<[PrintFraming]>([])
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source($0, singles: singles) }
            $0.continuousClock = ContinuousClock()
        }
        await store.send(.task).finish()
        #expect(store.isStrip)
        store.send(.selectFrame(1))
        let adjustment = try #require(store.photoAdjustment)
        let area = PrintLayoutGeometry.area(format: store.format, paper: store.cover.paper)
        let rects = PrintLayoutGeometry.rects(store.layout.shape, aspects: input.aspects, area: area,
                                              style: store.layout.style)
        #expect(adjustment.id == input.photoIDs[1] && adjustment.cell == rects[1].size)
        #expect(adjustment.framing == PrintCellFraming() && adjustment.aspect == 9.0 / 16.0)

        let applied = PrintCellFraming(zoom: 2.5, x: 0.2, y: 0.9)
        await store.send(.photoAdjusted(id: adjustment.id, applied)).finish()
        #expect(store.selectedCellFraming == applied && store.renderStrip?.frames[1].cell == applied)
        #expect(store.photoAdjustment?.framing == applied)
        // 화면을 연 뒤 다른 사진이 골라졌으면 받지 않는다.
        store.send(.selectFrame(0))
        await store.send(.photoAdjusted(id: adjustment.id, PrintCellFraming(zoom: 4))).finish()
        #expect(store.cellFramings[input.photoIDs[1]] == applied && store.cellFramings[input.photoIDs[0]] == nil)
        // 가운데로 되돌리면 기본값으로 지운다.
        store.send(.selectFrame(1))
        await store.send(.photoAdjusted(id: adjustment.id, PrintCellFraming())).finish()
        #expect(store.cellFramings[input.photoIDs[1]] == nil)
        // 다른 탭에서는 칸 구도를 열지 않는다.
        await store.send(.gradingChanged(true)).finish()
        #expect(store.photoAdjustment == nil)
    }

    @Test func singleFillOpensWithThePhotoAreaAndRendersTheZoom() async throws {
        let input = try photos([(16, 9), (9, 16)])
        let singles = LockIsolated<[PrintFraming]>([])
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source($0, singles: singles) }
            $0.continuousClock = ContinuousClock()
        }
        await store.send(.task).finish()
        await store.send(.stripModeChanged(false)).finish()
        await store.send(.framingTapped).finish()
        // 전체 보기에서는 옮길 것이 없다.
        #expect(store.isFraming && !store.activeFraming.fill && store.photoAdjustment == nil)
        let id = input.photoIDs[store.selectedIndex]
        await store.send(.photoAdjusted(id: id, PrintCellFraming(zoom: 2))).finish()
        #expect(store.activeFraming == PrintFraming())

        await store.send(.fillChanged(true)).finish()
        let adjustment = try #require(store.photoAdjustment)
        #expect(adjustment.cell == PrintCoverGeometry(format: store.format, paper: store.cover.paper).photo.size)
        #expect(adjustment.framing == PrintCellFraming())
        await store.send(.photoAdjusted(id: id, PrintCellFraming(zoom: 2, x: 0.25, y: 0.75))).finish()
        let expected = PrintFraming(fill: true, horizontal: 0.25, vertical: 0.75, zoom: 2)
        #expect(store.activeFraming == expected && singles.value.last == expected)
        #expect(store.jpeg == Data("single-\(Double(store.selectedIndex))-2.0".utf8))
        // 범위를 벗어난 값은 잘라서 받는다.
        await store.send(.photoAdjusted(id: id, PrintCellFraming(zoom: 9, x: 2, y: -1))).finish()
        #expect(store.activeFraming == PrintFraming(fill: true, horizontal: 1, vertical: 0, zoom: 4))
    }
}
