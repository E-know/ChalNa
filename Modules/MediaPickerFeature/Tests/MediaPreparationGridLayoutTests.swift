import Testing
@testable import MediaPickerFeature

struct MediaPreparationGridLayoutTests {
    @Test func sixMediaFillThreeByThreeWithOneLargeTile() {
        let layout = MediaPreparationGridLayout(total: 6)

        #expect(layout.columns == 3 && layout.rows == 3)
        #expect(layout.tiles == [
            .init(index: 0, column: 0, row: 0, span: 2),
            .init(index: 1, column: 2, row: 0, span: 1),
            .init(index: 2, column: 2, row: 1, span: 1),
            .init(index: 3, column: 0, row: 2, span: 1),
            .init(index: 4, column: 1, row: 2, span: 1),
            .init(index: 5, column: 2, row: 2, span: 1),
        ])
    }

    @Test func nineMediaFillThreeByThreeWithRegularTiles() {
        let layout = MediaPreparationGridLayout(total: 9)

        #expect(layout.columns == 3 && layout.rows == 3)
        #expect(layout.tiles == (0..<9).map { index in
            .init(index: index, column: index % 3, row: index / 3, span: 1)
        })
    }

    @Test(arguments: [-1, 0])
    func nonPositiveCountsProduceAnEmptyGrid(total: Int) {
        let layout = MediaPreparationGridLayout(total: total)

        #expect(layout.columns == 0 && layout.rows == 0)
        #expect(layout.tiles.isEmpty)
    }

    @Test func oneMediaStaysRegularWhenBothLayoutsHaveTheSameAspect() {
        let layout = MediaPreparationGridLayout(total: 1)

        #expect(layout.columns == 1 && layout.rows == 1)
        #expect(layout.tiles == [.init(index: 0, column: 0, row: 0, span: 1)])
    }

    @Test(arguments: [2, 3, 4, 5, 7, 8, 10, 11, 13, 30, 97, 320, 997])
    func eachCellIsCoveredOnceInSelectionOrder(total: Int) {
        let layout = MediaPreparationGridLayout(total: total)
        var occupied: Set<Int> = []

        #expect(layout.tiles.map(\.index) == Array(0..<total))
        #expect(layout.tiles.filter { $0.span == 2 }.count <= 1)

        for tile in layout.tiles {
            #expect((1...2).contains(tile.span))
            #expect(tile.row >= 0 && tile.row + tile.span <= layout.rows)
            #expect(tile.column >= 0 && tile.column + tile.span <= layout.columns)
            for row in tile.row..<(tile.row + tile.span) {
                for column in tile.column..<(tile.column + tile.span) {
                    let inserted = occupied.insert(row * layout.columns + column).inserted
                    #expect(inserted)
                }
            }
        }
        #expect(occupied.count == layout.rows * layout.columns)
    }
}
