import SwiftUI

/// Tiles in wrapping rows with an "add" tile last (e.g. goals + New goal).
///
/// The rule for every such row in Tide: the add tile stays beside the tiles
/// whenever there is room for it, and only wraps onto a line of its own when
/// there is not. Tiles are at least `minTileWidth` wide and share each row
/// evenly; the add tile is `trailingWidth` wide and as tall as its row. Put the
/// add tile last among the subviews.
struct TileWrap: Layout {
    var minTileWidth: CGFloat = 230
    var trailingWidth: CGFloat = 140
    var minHeight: CGFloat = 80
    var spacing: CGFloat = 12

    struct Placement: Equatable {
        var index: Int
        var x: CGFloat
        var width: CGFloat
    }

    /// Rows of placements for `count` subviews (the last is the add tile).
    static func rows(width: CGFloat, count: Int, minTileWidth: CGFloat,
                     trailingWidth: CGFloat, spacing: CGFloat) -> [[Placement]] {
        guard count > 0 else { return [] }
        let tiles = count - 1
        let columns = max(1, Int(((width + spacing) / (minTileWidth + spacing)).rounded(.down)))
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var rows: [[Placement]] = []
        var start = 0
        while start < tiles {
            let end = min(tiles, start + columns)
            rows.append((start..<end).enumerated().map { slot, index in
                Placement(index: index, x: CGFloat(slot) * (columnWidth + spacing), width: columnWidth)
            })
            start = end
        }
        let addIndex = count - 1
        guard var last = rows.last else {
            return [[Placement(index: addIndex, x: 0, width: min(trailingWidth, width))]]
        }
        let used = last.count
        if used < columns {
            // A free column: the add tile takes its start.
            last.append(Placement(index: addIndex, x: CGFloat(used) * (columnWidth + spacing), width: trailingWidth))
            rows[rows.count - 1] = last
        } else if CGFloat(used) * (minTileWidth + spacing) + trailingWidth <= width {
            // A full row with room to spare: its tiles narrow to make space.
            let tileWidth = (width - trailingWidth - spacing * CGFloat(used)) / CGFloat(used)
            last = last.enumerated().map { slot, placement in
                Placement(index: placement.index, x: CGFloat(slot) * (tileWidth + spacing), width: tileWidth)
            }
            last.append(Placement(index: addIndex, x: width - trailingWidth, width: trailingWidth))
            rows[rows.count - 1] = last
        } else {
            rows.append([Placement(index: addIndex, x: 0, width: trailingWidth)])
        }
        return rows
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let rows = Self.rows(width: width, count: subviews.count, minTileWidth: minTileWidth,
                             trailingWidth: trailingWidth, spacing: spacing)
        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        var y: CGFloat = 0
        for row in rows {
            let tileHeights = row.filter { $0.index != subviews.count - 1 }.map {
                subviews[$0.index].sizeThatFits(ProposedViewSize(width: $0.width, height: nil)).height
            }
            let height = max(minHeight, tileHeights.max() ?? 0)
            for placement in row {
                frames[placement.index] = CGRect(x: placement.x, y: y, width: placement.width, height: height)
            }
            y += height + spacing
        }
        return (frames, max(0, y - spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (minTileWidth * 3 + spacing * 2)
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}
