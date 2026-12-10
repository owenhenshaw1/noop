import Foundation
import GRDB

/// Personal fork: copy one time window of the store into a separate, small SQLite file for sharing.
///
/// The full `.noopbak` backup carries every raw per-second stream for the whole history, so it grows by
/// roughly 30 MB a day and is far too large to send just to ask about one night or one workout. This
/// writes only the window the user picked: every raw stream row whose `ts` falls inside it, the sleeps
/// and workouts that overlap it, and the small whole-history tables that give it context (daily scores,
/// device registry, migration bookkeeping).
///
/// The result is a plain SQLite file with the same table and column names as the main store, but with
/// no indexes and only some tables. It is deliberately NOT a backup: it carries no settings entry, and
/// the app shares it as a `.zip` so it can never be picked by Import and restored over a full store.
public enum RangeExportPlan {

    /// Raw streams keyed by `ts`, copied for rows with `from <= ts <= to`. Excludes the large waveform
    /// captures (PPG, ECG, v18 aux, raw batches), which are bulky and not used for sleep, workout or HRV
    /// questions.
    public static let rawTables = [
        "hrSample", "rrInterval", "sleepStateSample", "gravitySample", "skinTempSample", "stepSample",
        "respSample", "spo2Sample", "ppgHrSample", "battery", "event", "appleStepHour",
    ]

    /// Tables with a `startTs`/`endTs` span, copied when the span overlaps the window.
    public static let spanTables = ["sleepSession", "workout", "liveSession"]

    /// Small tables copied whole, for baselines and device context. No raw data, no coach chat, no lab
    /// results.
    public static let wholeTables = [
        "dailyMetric", "dayOwnership", "pairedDevice", "device", "journal", "grdb_migrations",
    ]
}

extension WhoopStore {

    /// Write the window `[from, to]` (unix seconds, inclusive) to a new SQLite file at `url`, replacing
    /// any file already there. Tables this store does not have are skipped. Returns the rows copied per
    /// table.
    @discardableResult
    public func exportRange(to url: URL, from: Int, to: Int) async throws -> [String: Int] {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm", "-journal"] {
            try? fm.removeItem(atPath: url.path + suffix)
        }
        return try await dbWriter.writeWithoutTransaction { db -> [String: Int] in
            let existing = Set(try String.fetchAll(db, sql: "SELECT name FROM main.sqlite_master WHERE type = 'table'"))
            try db.execute(sql: "ATTACH DATABASE ? AS share", arguments: [url.path])
            var counts: [String: Int] = [:]
            do {
                try db.inTransaction {
                    for t in RangeExportPlan.rawTables where existing.contains(t) {
                        try db.execute(sql: "CREATE TABLE share.\"\(t)\" AS SELECT * FROM main.\"\(t)\" WHERE ts BETWEEN ? AND ?",
                                       arguments: [from, to])
                        counts[t] = try Int.fetchOne(db, sql: "SELECT count(*) FROM share.\"\(t)\"") ?? 0
                    }
                    for t in RangeExportPlan.spanTables where existing.contains(t) {
                        try db.execute(sql: "CREATE TABLE share.\"\(t)\" AS SELECT * FROM main.\"\(t)\" WHERE startTs <= ? AND endTs >= ?",
                                       arguments: [to, from])
                        counts[t] = try Int.fetchOne(db, sql: "SELECT count(*) FROM share.\"\(t)\"") ?? 0
                    }
                    for t in RangeExportPlan.wholeTables where existing.contains(t) {
                        try db.execute(sql: "CREATE TABLE share.\"\(t)\" AS SELECT * FROM main.\"\(t)\"")
                        counts[t] = try Int.fetchOne(db, sql: "SELECT count(*) FROM share.\"\(t)\"") ?? 0
                    }
                    try db.execute(sql: "CREATE TABLE share.rangeExport (fromTs INTEGER, toTs INTEGER, exportedAt INTEGER)")
                    try db.execute(sql: "INSERT INTO share.rangeExport VALUES (?, ?, ?)",
                                   arguments: [from, to, Int(Date().timeIntervalSince1970)])
                    return .commit
                }
            } catch {
                try? db.execute(sql: "DETACH DATABASE share")
                throw error
            }
            try db.execute(sql: "DETACH DATABASE share")
            return counts
        }
    }
}
