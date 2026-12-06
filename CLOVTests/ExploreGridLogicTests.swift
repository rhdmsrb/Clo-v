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

struct SearchTopResultsTests {
    private func person(_ nickname: String, code: String? = nil) -> AuthorInfoWithId {
        AuthorInfoWithId(id: UUID(), nickname: nickname, accountCode: code ?? "CLOV-\(nickname.uppercased())", avatarUrl: nil)
    }

    private func tag(_ name: String, _ count: Int = 1) -> TagCount { TagCount(tag: name, lookCount: count) }

    @Test func exactMatchesComeFirst() {
        let maya = person("maya"), mayan = person("mayan")
        let items = SearchTopResults.mix(term: "Maya", people: [mayan, maya], tags: [tag("maya"), tag("mayatown")])
        #expect(Array(items.prefix(2)) == [.person(maya), .tag(tag("maya"))])
    }

    @Test func restAlternatesPeopleAndTags() {
        let a = person("aa"), b = person("ab"), c = person("ac")
        let items = SearchTopResults.mix(term: "a", people: [a, b, c], tags: [tag("work"), tag("party")])
        #expect(items == [.person(a), .tag(tag("work")), .person(b), .tag(tag("party")), .person(c)])
    }

    @Test func accountCodeCountsAsExact() {
        let mari = person("mari", code: "CLOV-FRND0001")
        let items = SearchTopResults.mix(term: "clov-frnd0001", people: [person("other"), mari], tags: [])
        #expect(items.first == .person(mari))
    }

    @Test func cappedAtTheLimit() {
        let people = (0..<10).map { person("p\($0)") }
        let tags = (0..<10).map { tag("t\($0)") }
        #expect(SearchTopResults.mix(term: "x", people: people, tags: tags).count == SearchTopResults.limit)
    }

    @Test func emptyInputsGiveNothing() {
        #expect(SearchTopResults.mix(term: "x", people: [], tags: []).isEmpty)
    }
}

struct TagCountTextTests {
    @Test func knownTagsUseTheirDisplaySpellingWithACount() {
        #expect(TagCountText.label(for: TagCount(tag: "smart casual", lookCount: 128)) == "Smart casual · 128 looks")
    }

    @Test func oneLookIsSingular() {
        #expect(TagCountText.label(for: TagCount(tag: "work", lookCount: 1)) == "Work · 1 look")
    }

    @Test func unknownCountShowsJustTheName() {
        #expect(TagCountText.label(for: TagCount(tag: "y2k", lookCount: 0)) == "y2k")
    }
}
