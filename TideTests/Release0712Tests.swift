import Foundation
import SwiftUI
import Testing
@testable import Tide

/// 0.7.12: an add tile stays beside the tiles whenever there's room.
@Suite("0.7.12")
struct Release0712Tests {
    private func rows(_ width: CGFloat, _ count: Int) -> [[TileWrap.Placement]] {
        TileWrap.rows(width: width, count: count, minTileWidth: 230, trailingWidth: 140, spacing: 12)
    }

    @Test func addTileSitsBesideOneTileInANarrowColumn() {
        // 450 wide fits one 230 tile per row; the add tile still fits beside it.
        let result = rows(450, 2)
        #expect(result.count == 1)
        #expect(result[0].map(\.index) == [0, 1])
        #expect(result[0][1].x + result[0][1].width == 450)
        #expect(result[0][0].width >= 230)
    }

    @Test func addTileTakesAFreeColumn() {
        // Three columns, two tiles: the add tile starts in the third column.
        let result = rows(800, 3)
        #expect(result.count == 1)
        #expect(result[0].map(\.index) == [0, 1, 2])
    }

    @Test func addTileWrapsOnlyWhenThereIsNoRoom() {
        // Two columns of tiles fill 480; no room left for the add tile.
        let result = rows(480, 3)
        #expect(result.count == 2)
        #expect(result[1].map(\.index) == [2])
    }

    @Test func wideningNeverPushesTheAddTileDown() {
        var previous = Int.max
        for width in stride(from: 250, through: 1400, by: 10) {
            let count = rows(CGFloat(width), 3).count
            #expect(count <= previous, "width \(width)")
            previous = count
        }
    }

    @Test func onlyTheAddTile() {
        let result = rows(600, 1)
        #expect(result.count == 1)
        #expect(result[0].first?.index == 0)
    }
}
