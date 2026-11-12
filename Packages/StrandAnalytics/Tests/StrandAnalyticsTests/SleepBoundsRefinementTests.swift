import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class SleepBoundsRefinementTests: XCTestCase {
    private let start = 1_749_517_200
    private let eightHours = 8 * 3600

    private func flatNight(bpm: Int, tail: [(minutes: Int, bpm: Int)] = []) -> [HRSample] {
        var hr: [HRSample] = []
        let end = start + eightHours
        var tailStart = end
        for t in tail { tailStart -= t.minutes * 60 }
        for ts in start..<tailStart { hr.append(HRSample(ts: ts, bpm: bpm)) }
        var cursor = tailStart
        for t in tail {
            for ts in cursor..<(cursor + t.minutes * 60) { hr.append(HRSample(ts: ts, bpm: t.bpm)) }
            cursor += t.minutes * 60
        }
        return hr
    }

    private func lightNight() -> [StageSegment] {
        [StageSegment(start: start, end: start + eightHours, stage: "light")]
    }

    // MARK: tail

    func testTailWithSleepLevelHRIsUntouched() {
        let hr = flatNight(bpm: 52)
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: hr, bandSleepState: [])
        XCTAssertEqual(r.end, start + eightHours)
        XCTAssertEqual(r.stages, lightNight())
    }

    func testSustainedElevatedTailTrimsEnd() {
        // Last 20 min at median + 5: trimmed back by exactly those 20 min.
        let hr = flatNight(bpm: 52, tail: [(20, 57)])
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: hr, bandSleepState: [])
        XCTAssertEqual(r.end, start + eightHours - 20 * 60)
        XCTAssertEqual(r.stages.last?.end, r.end)
    }

    func testShortElevatedTailIsNotTrimmed() {
        let hr = flatNight(bpm: 52, tail: [(6, 57)])
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: hr, bandSleepState: [])
        XCTAssertEqual(r.end, start + eightHours)
    }

    func testOneDipInsideTailIsTolerated() {
        // 8 min high, 1 min at baseline, 8 min high: one dip in any rolling five is allowed.
        let hr = flatNight(bpm: 52, tail: [(8, 57), (1, 52), (8, 57)])
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: hr, bandSleepState: [])
        XCTAssertEqual(r.end, start + eightHours - 17 * 60)
    }

    func testTailTrimIsCapped() {
        let hr = flatNight(bpm: 52, tail: [(100, 57)])
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: hr, bandSleepState: [])
        XCTAssertEqual(r.end, start + eightHours - SleepBoundsRefinement.tailMaxMinutes * 60)
    }

    // MARK: onset

    func testBandWakeRunAtBedtimeBecomesWake() {
        // Band: 20 min wake, then asleep.
        var band: [(ts: Int, state: Int)] = []
        for ts in start..<(start + eightHours) { band.append((ts: ts, state: ts < start + 20 * 60 ? 0 : 2)) }
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: flatNight(bpm: 52), bandSleepState: band)
        XCTAssertEqual(r.stages.first?.stage, "wake")
        XCTAssertEqual(r.stages.first?.end, start + 20 * 60)
        XCTAssertEqual(r.stages.count, 2)
        XCTAssertEqual(r.stages[1].stage, "light")
    }

    func testBandWakeBlipIsIgnored() {
        var band: [(ts: Int, state: Int)] = []
        for ts in start..<(start + eightHours) { band.append((ts: ts, state: ts < start + 90 ? 0 : 2)) }
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: flatNight(bpm: 52), bandSleepState: band)
        XCTAssertEqual(r.stages, lightNight())
    }

    func testBandWakeOutsideOnsetWindowIsIgnored() {
        var band: [(ts: Int, state: Int)] = []
        for ts in start..<(start + eightHours) {
            let mid = ts >= start + 4 * 3600 && ts < start + 4 * 3600 + 20 * 60
            band.append((ts: ts, state: mid ? 0 : 2))
        }
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: flatNight(bpm: 52), bandSleepState: band)
        XCTAssertEqual(r.stages, lightNight())
    }

    func testNoBandStreamLeavesOnsetAlone() {
        let r = SleepBoundsRefinement.refine(start: start, end: start + eightHours, stages: lightNight(),
                                             hr: flatNight(bpm: 52), bandSleepState: [])
        XCTAssertEqual(r.stages, lightNight())
    }
}

final class SleepRestingHRPercentileTests: XCTestCase {
    func testPercentileOfKnownDistribution() {
        // 0..999 bpm-ish ramp (unrealistic values, exact arithmetic): p40 of 1000 samples is index 400.
        let start = 1_749_517_200
        let hr = (0..<1000).map { HRSample(ts: start + $0, bpm: 40 + $0 / 50) }   // 40...59, 50 each
        XCTAssertEqual(SleepBoundsRefinement.restingHRPercentile(start: start, end: start + 1000, hr: hr), 48)
    }

    func testTooSparseReturnsNil() {
        let start = 1_749_517_200
        let hr = (0..<100).map { HRSample(ts: start + $0, bpm: 50) }
        XCTAssertNil(SleepBoundsRefinement.restingHRPercentile(start: start, end: start + 100, hr: hr))
    }

    func testIgnoresZeroSamples() {
        let start = 1_749_517_200
        var hr = (0..<700).map { HRSample(ts: start + $0, bpm: 55) }
        hr += (700..<1400).map { HRSample(ts: start + $0, bpm: 0) }
        XCTAssertEqual(SleepBoundsRefinement.restingHRPercentile(start: start, end: start + 1400, hr: hr), 55)
    }
}
