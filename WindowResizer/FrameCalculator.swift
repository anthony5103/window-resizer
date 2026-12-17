import CoreGraphics

struct GridCell: Hashable, Sendable {
    let row: Int
    let column: Int
}

enum SnapPosition: CaseIterable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case fullScreen
}

/// Pure frame math. Every rect here uses a **top-left origin** (the Accessibility / CoreGraphics
/// convention), so grid row 0 is the top row and no coordinate flipping is needed.
enum FrameCalculator {
    static let gridRange = 1...8

    /// The bounding frame of `cells` inside `area`, or `nil` if there is nothing to place.
    static func frame(for cells: Set<GridCell>, rows: Int, columns: Int, in area: CGRect) -> CGRect? {
        guard rows > 0, columns > 0, let first = cells.first else { return nil }

        var minRow = first.row, maxRow = first.row
        var minCol = first.column, maxCol = first.column
        for cell in cells {
            minRow = min(minRow, cell.row)
            maxRow = max(maxRow, cell.row)
            minCol = min(minCol, cell.column)
            maxCol = max(maxCol, cell.column)
        }

        // Clamp so a stale selection from a larger grid can't produce an invalid range.
        let firstColumn = min(max(minCol, 0), columns - 1)
        let lastColumn = min(max(maxCol, 0), columns - 1)
        let firstRow = min(max(minRow, 0), rows - 1)
        let lastRow = min(max(maxRow, 0), rows - 1)

        return region(
            columns: firstColumn..<(lastColumn + 1), of: columns,
            rows: firstRow..<(lastRow + 1), of: rows,
            in: area)
    }

    static func frame(for snap: SnapPosition, in area: CGRect) -> CGRect {
        switch snap {
        case .leftHalf: region(columns: 0..<1, of: 2, rows: 0..<1, of: 1, in: area)
        case .rightHalf: region(columns: 1..<2, of: 2, rows: 0..<1, of: 1, in: area)
        case .topHalf: region(columns: 0..<1, of: 1, rows: 0..<1, of: 2, in: area)
        case .bottomHalf: region(columns: 0..<1, of: 1, rows: 1..<2, of: 2, in: area)
        case .fullScreen: area
        }
    }

    /// Edges are rounded individually and widths derived from them, so neighbouring regions
    /// share an exact edge instead of drifting by a pixel.
    private static func region(
        columns: Range<Int>, of columnCount: Int,
        rows: Range<Int>, of rowCount: Int,
        in area: CGRect
    ) -> CGRect {
        let left = edge(columns.lowerBound, of: columnCount, origin: area.minX, length: area.width)
        let right = edge(columns.upperBound, of: columnCount, origin: area.minX, length: area.width)
        let top = edge(rows.lowerBound, of: rowCount, origin: area.minY, length: area.height)
        let bottom = edge(rows.upperBound, of: rowCount, origin: area.minY, length: area.height)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func edge(_ index: Int, of count: Int, origin: CGFloat, length: CGFloat) -> CGFloat {
        (origin + length * CGFloat(index) / CGFloat(count)).rounded()
    }
}
