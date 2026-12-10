import SwiftUI
import StrandDesign

/// Personal fork: picker for `RangeShareExport`. Two date-time pickers (default: 6 pm yesterday to now)
/// and an Export button; the parent runs the export so its busy state and result alert are shared with
/// the other backup actions.
struct RangeExportSheet: View {
    @Binding var from: Date
    @Binding var to: Date
    let onExport: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space4) {
            Text("Export range")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
            Text("Exports heart rate, every heartbeat interval, motion, skin temperature and sleep data for the window below, plus your daily scores. A night is usually 2–3 MB.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            DatePicker("From", selection: $from, in: ...to, displayedComponents: [.date, .hourAndMinute])
            DatePicker("To", selection: $to, in: from...Date(), displayedComponents: [.date, .hourAndMinute])

            HStack(spacing: NoopMetrics.space3) {
                Button(String(localized: "Cancel"), action: onClose)
                    .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
                Button(String(localized: "Export…"), action: onExport)
                    .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                    .disabled(to <= from)
            }
        }
        .padding(NoopMetrics.space5)
        #if os(iOS)
        .presentationDetents([.medium])
        #else
        .frame(minWidth: 420)
        #endif
    }
}
