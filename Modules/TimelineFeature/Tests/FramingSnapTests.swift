import CoreGraphics
import Models
import Testing
@testable import TimelineFeature

struct FramingSnapTests {
    private static let landscapeSizes = [
        CGSize(width: 1920, height: 1080),
        CGSize(width: 1600, height: 1200),
        CGSize(width: 1080, height: 1080),
    ]
    private let canvas = CGSize(width: 270, height: 480)

    @Test(arguments: landscapeSizes, [ClipRotation.r0, .r90])
    func pinchFitsBothSidesOfTheCanvas(display: CGSize, rotation: ClipRotation) throws {
        let fillRect = rect(.fill, display: display, rotation: rotation)
        let raw = ClipTransform(scale: (canvas.width - 6) / fillRect.width,
                                offset: CGPoint(x: 2 / canvas.width, y: 0.12))

        let fit = try #require(resolve(raw, display: display, rotation: rotation, isScaling: true))
        let fittedRect = rect(fit.transform, display: display, rotation: rotation)

        #expect(fit.horizontalEdge == .both)
        #expect(abs(fittedRect.minX) < 0.0001)
        #expect(abs(fittedRect.maxX - canvas.width) < 0.0001)
        #expect(fit.transform.offset.y == raw.offset.y)
    }

    @Test(arguments: [FramingSnap.Edge.leading, .trailing])
    func panSnapsOneEdgeWithoutChangingScaleOrVerticalOffset(edge: FramingSnap.Edge) throws {
        let display = Self.landscapeSizes[0]
        let fillRect = rect(.fill, display: display)
        let scale = 160 / fillRect.width
        let shift = (canvas.width - 160) / 2 - 5
        let raw = ClipTransform(scale: scale,
                                offset: CGPoint(x: (edge == .leading ? -shift : shift) / canvas.width, y: -0.23))

        let snap = try #require(resolve(raw, display: display))
        let snappedRect = rect(snap.transform, display: display)

        #expect(snap.horizontalEdge == edge)
        #expect(abs(snappedRect.minX - (edge == .leading ? 0 : canvas.width - 160)) < 0.0001)
        #expect(snap.transform.scale == raw.scale)
        #expect(snap.transform.offset.y == raw.offset.y)
    }

    @Test func aPanNearBothEdgesPreservesZoom() throws {
        let display = Self.landscapeSizes[2]
        let raw = ClipTransform(scale: (canvas.width - 8) / rect(.fill, display: display).width,
                                offset: CGPoint(x: -1 / canvas.width, y: 0))

        let snap = try #require(resolve(raw, display: display))
        #expect(snap.horizontalEdge == .leading)
        #expect(snap.transform.scale == raw.scale)
    }

    @Test func retentionReleasesWhenRawDragMovesPastTheEdge() throws {
        let display = Self.landscapeSizes[1]
        let scale = 160 / rect(.fill, display: display).width
        let alignedX = (160 - canvas.width) / (2 * canvas.width)
        var raw = ClipTransform(scale: scale, offset: CGPoint(x: alignedX, y: 0))
        let initial = try #require(resolve(raw, display: display))

        raw.offset.x = alignedX + 10 / canvas.width
        #expect(resolve(raw, display: display) == nil)
        let retained = try #require(resolve(raw, display: display, retaining: initial))
        #expect(abs(retained.transform.offset.x - alignedX) < 0.0001)

        raw.offset.x = alignedX + 13 / canvas.width
        #expect(resolve(raw, display: display, retaining: retained) == nil)
    }

    @Test(arguments: [ClipRotation.r0, .r90])
    func pinchFitsBothVerticalEdges(rotation: ClipRotation) throws {
        let display = CGSize(width: 1080, height: 1440)
        let fillRect = rect(.fill, display: display, rotation: rotation)
        let raw = ClipTransform(scale: (canvas.height - 6) / fillRect.height,
                                offset: CGPoint(x: 0.08, y: 2 / canvas.height))

        let fit = try #require(resolve(raw, display: display, rotation: rotation, isScaling: true))
        let fittedRect = rect(fit.transform, display: display, rotation: rotation)

        #expect(fit.verticalEdge == .both)
        #expect(abs(fittedRect.minY) < 0.0001)
        #expect(abs(fittedRect.maxY - canvas.height) < 0.0001)
        #expect(fit.transform.offset.x == raw.offset.x)
    }

    @Test(arguments: [FramingSnap.Edge.leading, .trailing])
    func panSnapsBothAxesAndReleasesThemIndependently(edge: FramingSnap.Edge) throws {
        let display = Self.landscapeSizes[0]
        let scale = 160 / rect(.fill, display: display).width
        let clip = rect(ClipTransform(scale: scale), display: display)
        let direction: CGFloat = edge == .leading ? 1 : -1
        let alignedX = -direction * clip.minX / canvas.width
        let alignedY = -direction * clip.minY / canvas.height
        var raw = ClipTransform(scale: scale, offset: CGPoint(
            x: alignedX + direction * 5 / canvas.width, y: alignedY + direction * 5 / canvas.height
        ))

        let verticalPan = try #require(resolve(raw, display: display, translation: CGSize(width: 0, height: 1)))
        #expect(verticalPan.horizontalEdge == nil)
        #expect(verticalPan.verticalEdge == edge)
        #expect(verticalPan.transform.offset.x == raw.offset.x)

        let corner = try #require(resolve(raw, display: display, translation: CGSize(width: 1, height: 1)))
        #expect(corner.horizontalEdge == edge)
        #expect(corner.verticalEdge == edge)
        #expect(corner.transform.scale == scale)
        #expect(abs(corner.transform.offset.x - alignedX) < 0.0001)
        #expect(abs(corner.transform.offset.y - alignedY) < 0.0001)

        raw.offset.x = alignedX + direction * 13 / canvas.width
        raw.offset.y = alignedY + direction * 10 / canvas.height
        let retained = try #require(resolve(raw, display: display, retaining: corner))
        #expect(retained.horizontalEdge == nil)
        #expect(retained.verticalEdge == edge)
        #expect(retained.transform.offset.x == raw.offset.x)
        #expect(abs(retained.transform.offset.y - alignedY) < 0.0001)

        raw.offset.y = alignedY + direction * 13 / canvas.height
        #expect(resolve(raw, display: display, retaining: retained) == nil)
    }

    @Test func competingPinchFitsKeepOneScaleAndAllowPanningTheOtherAxis() throws {
        let display = CGSize(width: 268, height: 480)
        var raw = ClipTransform(scale: 0.99, offset: CGPoint(x: 3 / canvas.width, y: 0))

        let fit = try #require(resolve(raw, display: display, isScaling: true, translation: .zero))
        let fittedRect = rect(fit.transform, display: display)
        #expect(fit.horizontalEdge == nil)
        #expect(fit.verticalEdge == .both)
        #expect(fit.transform.offset.x == raw.offset.x)
        #expect(abs(fittedRect.minY) < 0.0001)
        #expect(abs(fittedRect.maxY - canvas.height) < 0.0001)

        let panned = try #require(resolve(raw, display: display, retaining: fit))
        #expect(panned.horizontalEdge == .trailing)
        #expect(panned.verticalEdge == .both)
        #expect(abs(rect(panned.transform, display: display).maxX - canvas.width) < 0.0001)

        raw.scale = 0.998
        let retained = try #require(resolve(raw, display: display, isScaling: true, translation: .zero, retaining: panned))
        #expect(retained.verticalEdge == .both)
        #expect(abs(retained.transform.scale - fit.transform.scale) < 0.0001)
    }

    @Test(arguments: [CGFloat(0.99), 0.999])
    func matchingAspectRatioSnapsBothAxesToTheExactDefault(scale: CGFloat) throws {
        let display = CGSize(width: 1080, height: 1920)
        let raw = ClipTransform(scale: scale, offset: CGPoint(x: 3.1 / canvas.width, y: 3.1 / canvas.height))

        let fit = try #require(resolve(raw, display: display, isScaling: true))
        #expect(fit.horizontalEdge == .both)
        #expect(fit.verticalEdge == .both)
        #expect(fit.transform == .fill)
    }

    private func rect(_ transform: ClipTransform, display: CGSize, rotation: ClipRotation = .r0) -> CGRect {
        ClipFraming.resolvedRect(display: display, rotation: rotation, render: canvas, transform: transform)
    }

    private func resolve(
        _ raw: ClipTransform, display: CGSize, rotation: ClipRotation = .r0,
        isScaling: Bool = false, translation: CGSize? = nil, retaining previous: FramingSnap? = nil
    ) -> FramingSnap? {
        FramingSnap.resolve(
            raw, rect: rect(raw, display: display, rotation: rotation), canvas: canvas,
            isScaling: isScaling, translation: translation ?? (isScaling ? .zero : CGSize(width: 1, height: 0)),
            retaining: previous
        )
    }
}
