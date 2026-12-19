import XCTest
import WhoopStore
@testable import StrandAnalytics

final class SleepNightTwinsTests: XCTestCase {
    private func s(_ start: Int, _ end: Int, edited: Bool = false) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil,
                           stagesJSON: nil, userEdited: edited)
    }

    func testTruncatedTwinWrittenLastLosesToFullNight() {
        // Days are visited newest first: the full night (from the day it ends on) comes before the
        // earlier day's midnight-cut copy. The Dec 11 store values.
        let out = SleepNightTwins.collapse([s(1797050234, 1797084303), s(1797050234, 1797054660)])
        XCTAssertEqual(out.map(\.endTs), [1797084303])
    }

    func testOrderDoesNotMatter() {
        let out = SleepNightTwins.collapse([s(100, 200), s(100, 900)])
        XCTAssertEqual(out.map(\.endTs), [900])
    }

    func testDistinctStartsAreAllKeptInOrder() {
        let out = SleepNightTwins.collapse([s(300, 400), s(100, 200), s(300, 350), s(500, 600)])
        XCTAssertEqual(out.map(\.startTs), [300, 100, 500])
        XCTAssertEqual(out.map(\.endTs), [400, 200, 600])
    }

    func testHandEditedRowWinsEvenIfShorter() {
        let out = SleepNightTwins.collapse([s(100, 900), s(100, 500, edited: true)])
        XCTAssertEqual(out.map(\.endTs), [500])
        XCTAssertTrue(out[0].userEdited)
    }
}
