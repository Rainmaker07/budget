import Testing
@testable import TideKit

@Suite("Paging")
struct PagingTests {
    @Test func pagesAndRanges() {
        let paging = Paging(total: 149, pageSize: 50)
        #expect(paging.pageCount == 3)
        #expect(paging.isPaged)
        #expect(paging.range(of: 0) == 0..<50)
        #expect(paging.range(of: 2) == 100..<149)
        #expect(paging.range(of: 9) == 100..<149)
        #expect(paging.label(for: 0) == "1–50 of 149")
        #expect(paging.label(for: 2) == "101–149 of 149")
    }

    @Test func smallAndEmptyLists() {
        #expect(!Paging(total: 50).isPaged)
        #expect(Paging(total: 51).isPaged)
        let empty = Paging(total: 0)
        #expect(empty.pageCount == 1)
        #expect(empty.range(of: 0).isEmpty)
        #expect(empty.label(for: 0) == "0 of 0")
        #expect(empty.buttons(current: 0) == [0])
    }

    @Test func buttonsShortenLongBars() {
        #expect(Paging(total: 349).buttons(current: 0) == [0, 1, 2, 3, 4, 5, 6])
        let long = Paging(total: 1000) // 20 pages
        #expect(long.buttons(current: 0) == [0, 1, 2, 3, 4, nil, 19])
        #expect(long.buttons(current: 10) == [0, nil, 9, 10, 11, nil, 19])
        #expect(long.buttons(current: 19) == [0, nil, 15, 16, 17, 18, 19])
        #expect(long.buttons(current: 4) == [0, nil, 3, 4, 5, nil, 19])
        #expect(long.buttons(current: 3) == [0, 1, 2, 3, 4, nil, 19])
    }
}
