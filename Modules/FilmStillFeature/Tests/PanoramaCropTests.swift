import CoreGraphics
import Testing
@testable import FilmStillFeature

struct PanoramaCropTests {
    @Test func overflowUsesOnlyTheAxisThatCanMove() {
        let wide = PanoramaCrop(sourceAspect: 3.2, count: 2, pageWidth: 100)
        #expect(wide.isHorizontal)
        #expect(wide.travel == 200)
        #expect(wide.position(from: 0.5, translation: CGSize(width: -100, height: 1000)) == 1)
        #expect(wide.position(from: 0.5, translation: CGSize(width: 120, height: -120)) == 0)
        let tall = PanoramaCrop(sourceAspect: 0.8, count: 3, pageWidth: 100)
        #expect(!tall.isHorizontal)
        #expect(tall.travel == 250)
        #expect(tall.position(from: 0.5, translation: CGSize(width: -150, height: 125)) == 0)
        #expect(tall.position(from: 0.5, translation: CGSize(width: 70, height: -125)) == 1)
    }

    @Test func enlargedPageUsesTheSameCoordinatesAsTheWholePhoto() {
        let small = PanoramaCrop(sourceAspect: 1, count: 3, pageWidth: 100)
        let large = PanoramaCrop(sourceAspect: 1, count: 3, pageWidth: 200)
        #expect(small.position(from: 0.5, translation: CGSize(width: 0, height: -20)) ==
                large.position(from: 0.5, translation: CGSize(width: 0, height: -40)))
    }

    @Test(arguments: [CGFloat(0), .nan, .infinity, 1.6])
    func ignoresInvalidOrAlreadyFittedSource(_ aspect: CGFloat) {
        let crop = PanoramaCrop(sourceAspect: aspect, count: 2, pageWidth: 100)
        #expect(crop.travel == 0)
        #expect(crop.position(from: 0.2, translation: CGSize(width: -40, height: 90)) == 0.2)
    }
}
