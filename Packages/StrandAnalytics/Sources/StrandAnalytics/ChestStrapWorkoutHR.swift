import Foundation
import WhoopStore

/// Personal fork: a manual workout reads its heart rate from a paired chest strap when one recorded the
/// session, instead of from the WHOOP band.
///
/// Why: wrist optical HR is unreliable in exactly the sessions a chest strap gets worn for. On a steady
/// run it locks onto step cadence and reads high (one logged run: Polar H10 averaged 143 bpm, the band
/// 157); in hockey, stick grip and wrist flexion disturb it. A manual workout used to read only the
/// WHOOP's samples, so a fully recorded chest-strap session was ignored and the workout scored from the
/// band once it offloaded.
///
/// Rule: among the eligible straps, take the one with the most samples in the window, provided it covers
/// at least `minSamplesPerSecond` of the window. Otherwise return nil and the caller keeps its existing
/// read. A strap that only connected for a few minutes therefore never replaces a full band trace, and
/// the choice is the whole strap or none: no per-second mixing of chest and wrist samples.
///
/// Pure and deterministic, so it is unit-tested without a store.
public enum ChestStrapWorkoutHR {

    /// Samples per second of window a strap must reach. An H10 over BLE delivers roughly 0.8/s with
    /// normal dropouts, so 0.5 keeps a real session and rejects a strap that was only briefly connected.
    public static let minSamplesPerSecond = 0.5

    /// Paired devices that count as a chest strap here: a live BLE heart-rate source that is neither a
    /// WHOOP nor an Oura ring (both are wrist or finger optical sensors).
    public static func eligibleStrapIds(_ paired: [PairedDevice]) -> [String] {
        paired.filter { d in
            d.sourceKind == .liveBLE
                && d.capabilities.contains(.hr)
                && d.brand.caseInsensitiveCompare("WHOOP") != .orderedSame
                && d.brand.caseInsensitiveCompare("Oura") != .orderedSame
        }.map(\.id)
    }

    /// The strap whose samples should score a window of `windowSeconds`, or nil to keep the default
    /// read. `counts` pairs each eligible strap id with its sample count in the window. Ties resolve to
    /// the earlier entry, so the result is stable for a given registry order.
    public static func pick(windowSeconds: Int, counts: [(id: String, samples: Int)]) -> String? {
        guard windowSeconds > 0 else { return nil }
        let needed = Double(windowSeconds) * minSamplesPerSecond
        var best: (id: String, samples: Int)?
        for c in counts where Double(c.samples) >= needed {
            if best == nil || c.samples > best!.samples { best = c }
        }
        return best?.id
    }
}
