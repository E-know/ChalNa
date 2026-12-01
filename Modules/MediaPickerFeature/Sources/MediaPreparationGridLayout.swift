struct MediaPreparationGridLayout: Equatable {
    struct Tile: Equatable {
        let index: Int
        let column: Int
        let row: Int
        let span: Int
    }

    let columns: Int
    let rows: Int
    let tiles: [Tile]

    init(total: Int) {
        guard total > 0 else {
            columns = 0
            rows = 0
            tiles = []
            return
        }

        let regular = Self.balancedDimensions(for: total)
        // A 2×2 tile occupies three additional cells beyond its original cell.
        let expanded = Self.balancedDimensions(for: total + 3)
        let regularAspect = Double(regular.rows) / Double(regular.columns)
        let expandedAspect = Double(expanded.rows) / Double(expanded.columns)
        let expandsFirst = expanded.columns >= 2 && expandedAspect < regularAspect
        let dimensions = expandsFirst ? expanded : regular
        columns = dimensions.columns
        rows = dimensions.rows

        var tiles: [Tile] = []
        tiles.reserveCapacity(total)
        if expandsFirst {
            tiles.append(Tile(index: 0, column: 0, row: 0, span: 2))
        }
        for row in 0..<rows {
            for column in 0..<columns {
                if expandsFirst && row < 2 && column < 2 { continue }
                tiles.append(Tile(index: tiles.count, column: column, row: row, span: 1))
            }
        }
        self.tiles = tiles
    }

    private static func balancedDimensions(for cells: Int) -> (columns: Int, rows: Int) {
        var columns = Int(Double(cells).squareRoot())
        while cells % columns != 0 {
            columns -= 1
        }
        return (columns, cells / columns)
    }
}
