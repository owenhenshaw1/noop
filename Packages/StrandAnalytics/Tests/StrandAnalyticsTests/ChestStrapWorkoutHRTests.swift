import XCTest
import WhoopStore
@testable import StrandAnalytics

final class ChestStrapWorkoutHRTests: XCTestCase {

    private func device(_ id: String, brand: String, kind: SourceKind = .liveBLE,
                        caps: Set<Metric> = [.hr, .hrv]) -> PairedDevice {
        PairedDevice(id: id, brand: brand, model: brand, sourceKind: kind, capabilities: caps,
                     status: .paired, addedAt: 0, lastSeenAt: 0)
    }

    func testEligibleStrapsExcludeWristAndRingAndNonLive() {
        let paired = [
            device("my-whoop", brand: "WHOOP", caps: [.hr, .hrv, .sleep]),
            device("oura-1", brand: "Oura"),
            device("strap-polar", brand: "Polar"),
            device("garmin-file", brand: "Garmin", kind: .fileImport),
            device("strap-nohr", brand: "Wahoo", caps: [.hrv]),
            device("strap-garmin", brand: "Garmin"),
        ]
        XCTAssertEqual(ChestStrapWorkoutHR.eligibleStrapIds(paired), ["strap-polar", "strap-garmin"])
    }

    func testPicksStrapThatCoversTheWindow() {
        // 85-minute hockey game, H10 at ~0.83 samples/s (the logged Dec 1 session).
        let id = ChestStrapWorkoutHR.pick(windowSeconds: 5100, counts: [(id: "strap-polar", samples: 4244)])
        XCTAssertEqual(id, "strap-polar")
    }

    func testRejectsStrapThatOnlyBrieflyConnected() {
        // Ten minutes of strap data in a 90-minute window stays with the band.
        XCTAssertNil(ChestStrapWorkoutHR.pick(windowSeconds: 5400, counts: [(id: "strap-polar", samples: 600)]))
    }

    func testThresholdIsInclusive() {
        XCTAssertEqual(ChestStrapWorkoutHR.pick(windowSeconds: 1000, counts: [(id: "a", samples: 500)]), "a")
        XCTAssertNil(ChestStrapWorkoutHR.pick(windowSeconds: 1000, counts: [(id: "a", samples: 499)]))
    }

    func testMostSamplesWinsAndTiesKeepRegistryOrder() {
        XCTAssertEqual(ChestStrapWorkoutHR.pick(windowSeconds: 1000,
                                                counts: [(id: "a", samples: 600), (id: "b", samples: 900)]), "b")
        XCTAssertEqual(ChestStrapWorkoutHR.pick(windowSeconds: 1000,
                                                counts: [(id: "a", samples: 700), (id: "b", samples: 700)]), "a")
    }

    func testEmptyOrDegenerateWindow() {
        XCTAssertNil(ChestStrapWorkoutHR.pick(windowSeconds: 1000, counts: []))
        XCTAssertNil(ChestStrapWorkoutHR.pick(windowSeconds: 0, counts: [(id: "a", samples: 10)]))
    }
}
