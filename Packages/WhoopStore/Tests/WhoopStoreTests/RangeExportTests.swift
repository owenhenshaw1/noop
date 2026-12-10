import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

final class RangeExportTests: XCTestCase {

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("range-\(UUID().uuidString).sqlite")
    }

    private func seededStore() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "dev1", mac: nil, name: nil)
        let hr = (0..<100).map { HRSample(ts: 1000 + $0 * 10, bpm: 50 + $0 % 10) }      // ts 1000...1990
        let rr = (0..<100).map { RRInterval(ts: 1000 + $0 * 10, rrMs: 1000) }
        _ = try await store.insert(Streams(hr: hr, rr: rr), deviceId: "dev1")
        _ = try await store.upsertWorkouts([
            WorkoutRow(startTs: 1100, endTs: 1300, sport: "Running", source: "manual", durationS: 200,
                       energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil),
            WorkoutRow(startTs: 1800, endTs: 1900, sport: "Hockey", source: "manual", durationS: 100,
                       energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil),
        ], deviceId: "dev1")
        return store
    }

    func testCopiesOnlyTheWindowInclusive() async throws {
        let store = try await seededStore()
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let counts = try await store.exportRange(to: url, from: 1200, to: 1500)

        // Rows at ts 1200, 1210, ..., 1500 inclusive.
        XCTAssertEqual(counts["hrSample"], 31)
        XCTAssertEqual(counts["rrInterval"], 31)
        // Only the 1100-1300 workout overlaps 1200-1500.
        XCTAssertEqual(counts["workout"], 1)

        let q = try DatabaseQueue(path: url.path)
        try await q.read { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT min(ts) FROM hrSample"), 1200)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT max(ts) FROM hrSample"), 1500)
            XCTAssertEqual(try String.fetchOne(db, sql: "SELECT sport FROM workout"), "Running")
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT fromTs FROM rangeExport"), 1200)
            // Excluded tables are absent, not empty.
            XCTAssertFalse(try db.tableExists("ppgWaveformSample"))
            XCTAssertFalse(try db.tableExists("coachMessage"))
        }
    }

    func testReplacesAnExistingFileAndLeavesTheStoreUsable() async throws {
        let store = try await seededStore()
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try await store.exportRange(to: url, from: 1000, to: 1990)
        let second = try await store.exportRange(to: url, from: 1000, to: 1050)
        XCTAssertEqual(second["hrSample"], 6)

        // The share database was detached: the store still writes normally.
        let n = try await store.insert(Streams(hr: [HRSample(ts: 5000, bpm: 70)]), deviceId: "dev1")
        XCTAssertEqual(n.hr, 1)
    }
}
