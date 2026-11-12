import Foundation
import WhoopProtocol

// MARK: - Sleep-bounds refinement (personal fork)
//
// Two post-passes over an auto-detected night, applied after staging and before the session is
// persisted. Both were derived from one wearer's nights replayed against (a) that wearer's own
// hand-corrected wake times and (b) the same night scored by the official app, and both are
// deliberately conservative: when their evidence is absent they return the input untouched.
//
// 1. ONSET — the strap's own band sleep_state (v18 @81 high nibble: 0 wake / 1 still / 2 asleep /
//    3 up) scores the first minutes in bed. The official app's "asleep" time on the overlap night
//    coincided with the end of the band's WAKE (0) run, with the following STILL (1) phase counted as
//    sleep. Stage 0 starts the night at the first still gravity sample, so everything the band calls
//    wake inside the first `onsetWindowS` is relabelled wake. `start` (in-bed) is left as is.
//
// 2. TAIL — Stage 0 ends the night when the wrist starts moving, so lying still but awake in the
//    morning extends the night. On the wearer's corrected nights those minutes carry heart rate a few
//    bpm above the night median with no motion. When the final `tailMinMinutes`+ minutes of the run
//    sit at or above median + `tailHRDeltaBpm` (with at most `tailTolerance` dips in any rolling five),
//    the session end moves back to the start of that run and the stages are clipped. Capped at
//    `tailMaxMinutes` so a long elevated-HR morning can never swallow the night.
//
// Neither pass runs on a user-edited window (the restage path calls the stagers directly).
enum SleepBoundsRefinement {
    /// Enables both passes. Off reproduces upstream byte for byte.
    static let enabled = true

    // Onset
    static let onsetWindowS = 90 * 60
    /// A band-wake run shorter than this is a blip (a turn in bed), not wakefulness.
    static let onsetMinWakeS = 3 * 60

    // Tail
    static let tailHRDeltaBpm = 3.0
    static let tailMinMinutes = 10
    static let tailMaxMinutes = 60
    static let tailTolerance = 1
    static let tailLookbackMinutes = 120

    struct Result { let end: Int; let stages: [StageSegment] }

    // Resting HR
    /// Percentile of the night's HR samples reported as resting HR. 0.40 reproduced the official app's
    /// value within 1 bpm on both same-night comparisons (51/52) and its 30-day median (53) across nine
    /// nights; the lowest-5-min-bin definition sat 4 bpm below on all of them.
    static let restingHRPercentile = 0.40
    /// Fewer samples than this (10 min at 1 Hz) and the percentile is not meaningful: fall back.
    static let restingHRMinSamples = 600

    /// `restingHRPercentile` of the session's HR, or nil when too sparse.
    static func restingHRPercentile(start: Int, end: Int, hr: [HRSample]) -> Int? {
        guard enabled else { return nil }
        let v = hr.filter { $0.ts >= start && $0.ts <= end && $0.bpm > 0 }.map { $0.bpm }.sorted()
        guard v.count >= restingHRMinSamples else { return nil }
        let idx = min(v.count - 1, Int(Double(v.count) * restingHRPercentile))
        return v[idx]
    }

    static func refine(start: Int, end: Int, stages: [StageSegment],
                       hr: [HRSample], bandSleepState: [(ts: Int, state: Int)]) -> Result {
        guard enabled, end > start, !stages.isEmpty else { return Result(end: end, stages: stages) }
        var out = stages
        if let onset = bandWakeOnset(start: start, end: end, bandSleepState: bandSleepState), onset > start {
            out = relabel(out, from: start, to: onset, as: "wake")
        }
        let newEnd = hrTailEnd(start: start, end: end, hr: hr)
        if newEnd < end {
            out = clip(out, to: newEnd)
        }
        return Result(end: newEnd, stages: out)
    }

    /// End of the last band-WAKE (0) run inside the first `onsetWindowS`, or nil if the band never
    /// scored wake there (or there is no band stream).
    static func bandWakeOnset(start: Int, end: Int, bandSleepState: [(ts: Int, state: Int)]) -> Int? {
        guard !bandSleepState.isEmpty else { return nil }
        let windowEnd = min(end, start + onsetWindowS)
        // Majority state per minute, so a single mis-scored sample cannot open or close a run.
        var perMin: [Int: [Int]] = [:]
        for s in bandSleepState where s.ts >= start && s.ts < windowEnd {
            perMin[s.ts / 60, default: []].append(s.state)
        }
        guard !perMin.isEmpty else { return nil }
        let minutes = perMin.keys.sorted()
        func isWake(_ m: Int) -> Bool {
            let v = perMin[m]!
            return v.filter { $0 == 0 }.count * 2 > v.count
        }
        var lastRunEnd: Int? = nil
        var runStart: Int? = nil
        var prev: Int? = nil
        for m in minutes {
            if isWake(m) {
                if runStart == nil || (prev.map { m - $0 > 1 } ?? false) { runStart = m }
                if let rs = runStart, (m - rs + 1) * 60 >= onsetMinWakeS { lastRunEnd = (m + 1) * 60 }
            } else {
                runStart = nil
            }
            prev = m
        }
        return lastRunEnd
    }

    /// New session end if the final still minutes carry wake-level heart rate; otherwise `end`.
    static func hrTailEnd(start: Int, end: Int, hr: [HRSample]) -> Int {
        let night = hr.filter { $0.ts >= start && $0.ts <= end && $0.bpm > 0 }
        guard night.count >= 600 else { return end }
        let base = median(night.map { Double($0.bpm) })
        let thr = base + tailHRDeltaBpm
        var perMin: [Int: [Double]] = [:]
        let lookbackStart = end - tailLookbackMinutes * 60
        for s in night where s.ts >= lookbackStart { perMin[s.ts / 60, default: []].append(Double(s.bpm)) }
        let minutes = perMin.keys.sorted()
        guard minutes.count >= tailMinMinutes else { return end }
        let med = minutes.map { median(perMin[$0]!) }
        // Walk back from the end, tolerating `tailTolerance` sub-threshold minutes in any rolling five.
        var n = 0
        var recent: [Bool] = []
        var i = med.count - 1
        while i >= 0 {
            recent.append(med[i] < thr)
            if recent.suffix(5).filter({ $0 }).count > tailTolerance { break }
            n += 1; i -= 1
        }
        // The run must begin on an above-threshold minute.
        while n > 0 && med[med.count - n] < thr { n -= 1 }
        guard n >= tailMinMinutes else { return end }
        n = min(n, tailMaxMinutes)
        let newEnd = minutes[minutes.count - n] * 60
        return (newEnd > start + 60 * 60) ? newEnd : end
    }

    // MARK: helpers

    static func relabel(_ stages: [StageSegment], from a: Int, to b: Int, as stage: String) -> [StageSegment] {
        var out: [StageSegment] = []
        for s in stages {
            if s.end <= a || s.start >= b { out.append(s); continue }
            if s.start < a { out.append(StageSegment(start: s.start, end: a, stage: s.stage)) }
            out.append(StageSegment(start: max(s.start, a), end: min(s.end, b), stage: stage))
            if s.end > b { out.append(StageSegment(start: b, end: s.end, stage: s.stage)) }
        }
        return merge(out)
    }

    static func clip(_ stages: [StageSegment], to end: Int) -> [StageSegment] {
        var out: [StageSegment] = []
        for s in stages {
            if s.start >= end { continue }
            out.append(StageSegment(start: s.start, end: min(s.end, end), stage: s.stage))
        }
        return merge(out)
    }

    static func merge(_ stages: [StageSegment]) -> [StageSegment] {
        var out: [StageSegment] = []
        for s in stages where s.end > s.start {
            if let last = out.last, last.stage == s.stage, last.end == s.start {
                out[out.count - 1] = StageSegment(start: last.start, end: s.end, stage: s.stage)
            } else {
                out.append(s)
            }
        }
        return out
    }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        let m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
}
