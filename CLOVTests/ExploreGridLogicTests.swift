import Foundation
import Testing
@testable import CLOV

struct ExploreMosaicTests {
    @Test func noItemsMakesNoBlocks() {
        #expect(ExploreMosaic.blocks(count: 0, includePartial: true).isEmpty)
    }

    @Test func cycleIsRowFeatureRowMirroredFeature() {
        let blocks = ExploreMosaic.blocks(count: 12, includePartial: false)
        #expect(blocks == [
            .row(0..<3),
            .feature(large: 3, small: [4, 5], largeLeading: true),
            .row(6..<9),
            .feature(large: 9, small: [10, 11], largeLeading: false)
        ])
    }

    @Test func everyItemAppearsExactlyOnce() {
        let indices = ExploreMosaic.blocks(count: 31, includePartial: true).flatMap { block -> [Int] in
            switch block {
            case .row(let range): Array(range)
            case .feature(let large, let small, _): [large] + small
            }
        }
        #expect(indices == Array(0..<31))
    }

    @Test func partialTrailingBlockIsHiddenUntilComplete() {
        #expect(ExploreMosaic.blocks(count: 5, includePartial: false) == [.row(0..<3)])
        #expect(ExploreMosaic.blocks(count: 5, includePartial: true) == [.row(0..<3), .row(3..<5)])
    }

    @Test func existingBlocksKeepTheirShapeWhenMoreItemsLoad() {
        let before = ExploreMosaic.blocks(count: 9, includePartial: false)
        let after = ExploreMosaic.blocks(count: 15, includePartial: false)
        #expect(Array(after.prefix(before.count)) == before)
    }

    @Test func blockIdsAreUnique() {
        let ids = ExploreMosaic.blocks(count: 40, includePartial: true).map(\.id)
        #expect(Set(ids).count == ids.count)
    }
}

struct ExplorePagerTests {
    private func ids(_ count: Int) -> [UUID] { (0..<count).map { _ in UUID() } }

    @Test func fullPopularPageAdvancesOffset() {
        let page = ids(ExplorePager.pageSize)
        let (pager, fresh) = ExplorePager().receiving(fetchedCount: page.count, ids: page)
        #expect(pager.source == .popular)
        #expect(pager.offset == ExplorePager.pageSize)
        #expect(fresh == page)
        #expect(!pager.isExhausted)
    }

    @Test func shortPopularPageSwitchesToRecentFromTheStart() {
        let (pager, _) = ExplorePager().receiving(fetchedCount: 4, ids: ids(4))
        #expect(pager.source == .recent)
        #expect(pager.offset == 0)
        #expect(!pager.isExhausted)
    }

    @Test func popularStopsAtTheServerOffsetLimit() {
        var pager = ExplorePager()
        while pager.source == .popular {
            pager = pager.receiving(fetchedCount: ExplorePager.pageSize, ids: ids(ExplorePager.pageSize)).pager
        }
        #expect(pager.offset == 0)
        #expect(pager.seenIDs.count >= ExplorePager.popularOffsetLimit)
    }

    @Test func recentDropsPostsAlreadyShownAsPopular() {
        let popular = ids(3)
        let afterPopular = ExplorePager().receiving(fetchedCount: 3, ids: popular).pager
        let newer = ids(2)
        let (_, fresh) = afterPopular.receiving(fetchedCount: 5, ids: [popular[1]] + newer + [popular[0]])
        #expect(fresh == newer)
    }

    @Test func shortRecentPageExhausts() {
        let (pager, _) = ExplorePager(startingAt: .recent).receiving(fetchedCount: 7, ids: ids(7))
        #expect(pager.isExhausted)
        #expect(pager.offset == 7)
    }

    @Test func blockFilteredRowsStillCountTowardOffset() {
        // The server returned a full page, but blocked authors were dropped on the client.
        let (pager, fresh) = ExplorePager(startingAt: .recent)
            .receiving(fetchedCount: ExplorePager.pageSize, ids: ids(25))
        #expect(pager.offset == ExplorePager.pageSize)
        #expect(fresh.count == 25)
        #expect(!pager.isExhausted)
    }
}
