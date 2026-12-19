import Foundation
import WhoopStore

/// Personal fork: collapse the truncated "twin" of a night before it is persisted.
///
/// The re-score reads each day through to that day's local midnight (`sleepReadWindowEnd`), with a
/// 30-hour lookback. A night that starts before midnight is therefore seen twice: in full by the day it
/// ends on, and cut off at midnight by the day before. Usually the cut copy ends exactly at the read
/// boundary and the day attribution (`end` falls on the day) drops it. When a refinement pass pulls that
/// copy's end back from the boundary, it lands inside the earlier day and survives, carrying the SAME
/// detected `startTs` as the full night. Both go into one upsert batch keyed by `(deviceId, startTs)`,
/// the days are visited newest first, so the earlier day's cut copy is written last and wins. Seen on a
/// real store: two nights the strap scored asleep from about 21:30 to 07:00 were stored as 21:37–22:51
/// and 21:35–22:38, and stayed that way through every later sync.
///
/// Rule: among sessions sharing a `startTs`, keep the one that ends last (a hand-edited row, if any,
/// always wins). Order of first appearance is preserved.
public enum SleepNightTwins {
    public static func collapse(_ sessions: [CachedSleepSession]) -> [CachedSleepSession] {
        var bestIndex: [Int: Int] = [:]
        var out: [CachedSleepSession] = []
        for s in sessions {
            if let i = bestIndex[s.startTs] {
                let cur = out[i]
                let better: Bool
                if cur.userEdited != s.userEdited { better = s.userEdited } else { better = s.endTs > cur.endTs }
                if better { out[i] = s }
            } else {
                bestIndex[s.startTs] = out.count
                out.append(s)
            }
        }
        return out
    }
}
