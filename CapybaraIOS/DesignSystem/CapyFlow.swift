import SwiftUI

/// Lays chips out side by side and wraps onto the next line when the row is full; a chip wider
/// than the row gets the whole row and wraps its text.
nonisolated struct CapyFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, in: width)
        let height = rows.last.map { $0.minY + $0.height } ?? 0
        let widest = rows.map(\.width).max() ?? 0
        return CGSize(width: width.isFinite ? width : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, in: bounds.width) {
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.minX, y: bounds.minY + row.minY),
                    proposal: ProposedViewSize(width: item.size.width, height: item.size.height)
                )
            }
        }
    }

    nonisolated private struct Item {
        var index: Int
        var minX: CGFloat
        var size: CGSize
    }

    nonisolated private struct Row {
        var items: [Item] = []
        var minY: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let minX = row.items.isEmpty ? 0 : row.width + spacing
            if !row.items.isEmpty, minX + size.width > width {
                rows.append(row)
                row = Row(minY: row.minY + row.height + spacing)
                row.items.append(Item(index: index, minX: 0, size: size))
                row.width = size.width
                row.height = size.height
            } else {
                row.items.append(Item(index: index, minX: minX, size: size))
                row.width = minX + size.width
                row.height = max(row.height, size.height)
            }
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
