import CoreGraphics
import Testing
@testable import FilmStillFeature

struct FilmStripGeometryTests {
    @Test(arguments: FilmStillFormat.allCases)
    func tracksExactOutputPixelsAndCropDirections(_ format: FilmStillFormat) {
        let geometry = FilmStripGeometry(format: format)
        let cells = (0..<3).map(geometry.rect(for:))
        #expect(cells[0].minY == 40)
        #expect(cells[2].maxY == CGFloat(format.height) - 40)
        #expect(cells[1].minY - cells[0].maxY == 14)
        #expect(cells[2].minY - cells[1].maxY == 14)
        #expect(cells.allSatisfy { $0.minX == 40 && $0.width == 1000 && $0.integral == $0 })
        #expect(geometry.position(from: 0.5, translation: -80, scale: 0.25) > 0.5)
        #expect(geometry.position(from: 0.5, translation: 9999, scale: 0.25) == 0)
        #expect(geometry.position(from: 0.5, translation: -9999, scale: 0.25) == 1)
        #expect(geometry.position(from: 0.5, translation: 10, scale: 0) == 0.5)
        let travel = (cells[0].width * 16 / 9 - cells[0].height) / 4
        #expect(geometry.position(from: 0.5, translation: travel * 0.5, scale: 0.25) == 0)
    }
}
