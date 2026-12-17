import SwiftUI

struct GridSelectionView: View {
    @Bindable var model: AppModel
    let onResize: (Set<GridCell>) -> Void
    let onSnap: (SnapPosition) -> Void

    @State private var selectedCells: Set<GridCell> = []
    @State private var dragStart: GridCell?
    @State private var hoveredCell: GridCell?

    var body: some View {
        VStack(spacing: 12) {
            if !model.isTrusted {
                permissionBanner
            }

            HStack {
                Text("Grid:")
                Stepper(value: $model.rows, in: FrameCalculator.gridRange) {
                    Text("Rows: \(model.rows)")
                }
                Stepper(value: $model.columns, in: FrameCalculator.gridRange) {
                    Text("Columns: \(model.columns)")
                }
            }
            .padding(.horizontal)

            Divider()

            gridView
                .frame(height: 300)
                .padding(.horizontal)

            Button {
                onResize(selectedCells)
            } label: {
                Text("Resize Window")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(selectedCells.isEmpty)
            .padding(.horizontal)

            if let message = model.statusMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }

            Divider()

            HStack(spacing: 8) {
                ForEach(SnapPosition.allCases, id: \.self) { position in
                    QuickSnapButton(position: position) { onSnap(position) }
                }
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 12)
        .frame(width: 400)
        // A new grid size invalidates any selection made on the old one.
        .onChange(of: model.rows) { selectedCells = [] }
        .onChange(of: model.columns) { selectedCells = [] }
    }

    private var permissionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Accessibility access is required to move windows.")
                .font(.caption)
            Spacer(minLength: 0)
            Button("Open Settings") { model.openAccessibilitySettings() }
                .controlSize(.small)
        }
        .padding(8)
        .background(.orange.opacity(0.15), in: .rect(cornerRadius: 8))
        .padding(.horizontal)
    }

    // MARK: - Grid

    private var gridView: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                drawGrid(in: &context, size: size)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hoveredCell = cell(at: location, in: geometry.size)
                case .ended: hoveredCell = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let current = cell(at: value.location, in: geometry.size)
                        let start = dragStart ?? current
                        dragStart = start
                        selectedCells = cells(from: start, to: current)
                    }
                    .onEnded { _ in dragStart = nil }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Window grid, \(model.rows) rows by \(model.columns) columns")
        .accessibilityValue("\(selectedCells.count) cells selected")
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let cellWidth = size.width / CGFloat(model.columns)
        let cellHeight = size.height / CGFloat(model.rows)

        for row in 0..<model.rows {
            for column in 0..<model.columns {
                let cell = GridCell(row: row, column: column)
                let rect = CGRect(
                    x: CGFloat(column) * cellWidth, y: CGFloat(row) * cellHeight,
                    width: cellWidth, height: cellHeight)

                let fill: Color =
                    selectedCells.contains(cell)
                    ? Color.accentColor.opacity(0.7)
                    : (hoveredCell == cell && dragStart == nil
                        ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.06))
                context.fill(Path(rect), with: .color(fill))
                context.stroke(Path(rect), with: .color(Color.primary.opacity(0.2)), lineWidth: 1)
            }
        }

        // One outline around the whole selection, drawn last so neighbouring cells can't cover it.
        if let first = selectedCells.first {
            let bounds = selectedCells.reduce(into: (first.row, first.row, first.column, first.column)) {
                $0 = (min($0.0, $1.row), max($0.1, $1.row), min($0.2, $1.column), max($0.3, $1.column))
            }
            let outline = CGRect(
                x: CGFloat(bounds.2) * cellWidth, y: CGFloat(bounds.0) * cellHeight,
                width: CGFloat(bounds.3 - bounds.2 + 1) * cellWidth,
                height: CGFloat(bounds.1 - bounds.0 + 1) * cellHeight)
            context.stroke(Path(outline.insetBy(dx: 1, dy: 1)), with: .color(.accentColor), lineWidth: 2)
        }
    }

    private func cell(at point: CGPoint, in size: CGSize) -> GridCell {
        guard size.width > 0, size.height > 0 else { return GridCell(row: 0, column: 0) }
        // Clamp as a CGFloat first; converting an out-of-range or non-finite value to Int traps.
        let column = min(max(point.x / size.width * CGFloat(model.columns), 0), CGFloat(model.columns - 1))
        let row = min(max(point.y / size.height * CGFloat(model.rows), 0), CGFloat(model.rows - 1))
        return GridCell(row: Int(row), column: Int(column))
    }

    private func cells(from start: GridCell, to end: GridCell) -> Set<GridCell> {
        var result = Set<GridCell>()
        for row in min(start.row, end.row)...max(start.row, end.row) {
            for column in min(start.column, end.column)...max(start.column, end.column) {
                result.insert(GridCell(row: row, column: column))
            }
        }
        return result
    }
}

// MARK: - Quick snap

extension SnapPosition {
    var title: String {
        switch self {
        case .leftHalf: "Left"
        case .rightHalf: "Right"
        case .topHalf: "Top"
        case .bottomHalf: "Bottom"
        case .fullScreen: "Full"
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: "arrow.left.square.fill"
        case .rightHalf: "arrow.right.square.fill"
        case .topHalf: "arrow.up.square.fill"
        case .bottomHalf: "arrow.down.square.fill"
        case .fullScreen: "arrow.up.left.and.arrow.down.right.square.fill"
        }
    }

    /// Display only; the actual key codes live in `HotkeyManager`.
    var shortcutLabel: String {
        switch self {
        case .leftHalf: "⌘⌥←"
        case .rightHalf: "⌘⌥→"
        case .topHalf: "⌘⌥↑"
        case .bottomHalf: "⌘⌥↓"
        case .fullScreen: "⌘⌥F"
        }
    }
}

struct QuickSnapButton: View {
    let position: SnapPosition
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: position.symbol)
                    .font(.title3)
                Text(position.title)
                    .font(.caption2)
                Text(position.shortcutLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 55)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("\(position.title) – \(position.shortcutLabel)")
        .accessibilityLabel("Snap \(position.title.lowercased())")
    }
}
