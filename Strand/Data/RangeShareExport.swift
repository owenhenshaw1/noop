import Foundation
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import WhoopStore
import ZIPFoundation

/// Personal fork: Settings → Backup & restore → "Export range…". Writes the chosen window of raw
/// streams plus daily scores (see `WhoopStore.exportRange`) into a small `.zip` for sharing, so asking
/// about one night or one workout does not need the full, ever-growing backup.
///
/// The archive is a `.zip`, never a `.noopbak`, so Import cannot restore a partial window over the
/// full store.
enum RangeShareExport {

    enum Result {
        case exported(URL, bytes: Int64)
        case cancelled
        case failure(String)
    }

    static func run(repo: Repository, from: Date, to: Date) async -> Result {
        guard to > from else { return .failure(String(localized: "The end of the range must be after the start.")) }
        guard let store = await repo.storeHandle() else {
            return .failure(String(localized: "The database isn't open yet. Try again in a moment."))
        }
        let name = fileName(from: from, to: to)
        do {
            let sqlite = NoopScratch.file("noop-range-\(UUID().uuidString).sqlite")
            let zipURL = NoopScratch.file(name)
            defer { try? FileManager.default.removeItem(at: sqlite) }
            try await store.exportRange(to: sqlite, from: Int(from.timeIntervalSince1970),
                                        to: Int(to.timeIntervalSince1970))
            try await Task.detached(priority: .userInitiated) {
                if FileManager.default.fileExists(atPath: zipURL.path) {
                    try FileManager.default.removeItem(at: zipURL)
                }
                let archive = try Archive(url: zipURL, accessMode: .create)
                try archive.addEntry(with: "noop-range.sqlite", fileURL: sqlite, compressionMethod: .deflate)
            }.value
            let bytes = ((try? FileManager.default.attributesOfItem(atPath: zipURL.path)[.size]) as? NSNumber)?
                .int64Value ?? 0

            #if os(macOS)
            let panel = NSSavePanel()
            panel.title = String(localized: "Export NOOP data range")
            panel.nameFieldStringValue = name
            panel.allowedContentTypes = [.zip]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let dest = panel.url else {
                try? FileManager.default.removeItem(at: zipURL)
                return .cancelled
            }
            if FileManager.default.fileExists(atPath: dest.path) {
                _ = try FileManager.default.replaceItemAt(dest, withItemAt: zipURL)
            } else {
                try FileManager.default.moveItem(at: zipURL, to: dest)
            }
            return .exported(dest, bytes: bytes)
            #else
            guard let dest = await DocumentPicker.export(zipURL) else { return .cancelled }
            return .exported(dest, bytes: bytes)
            #endif
        } catch {
            return .failure(String(localized: "Range export failed: \(error.localizedDescription)"))
        }
    }

    /// `noop-range-20261209-1800-to-20261210-0730.zip`, in local time.
    static func fileName(from: Date, to: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmm"
        return "noop-range-\(f.string(from: from))-to-\(f.string(from: to)).zip"
    }

    /// Default window: 6 pm yesterday to now, which covers last night's sleep and this morning.
    static func defaultFrom(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(byAdding: .hour, value: 18, to: yesterday) ?? yesterday
    }
}
