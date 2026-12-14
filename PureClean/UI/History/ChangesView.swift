import PureCleanKit
import SwiftUI

/// History → Changes: every folder that grew or shrank since an earlier scan, new large files, and
/// what PureClean moved to the Trash in the same period.
struct ChangesView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.byteStyle) private var byteStyle

    var body: some View {
        if let report = app.scan.growth {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline) {
                        GrowthBaselineCaption(report: report)
                        Spacer()
                        GrowthPeriodPicker()
                    }
                    let maxDelta = report.changes.map { abs($0.delta) }.max() ?? 1
                    let grew = report.changes.filter { $0.delta > 0 }
                    let shrank = report.changes.filter { $0.delta < 0 }
                    if report.changes.isEmpty {
                        Text("No folder changed by more than \(ByteFormat.string(GrowthAnalyzer.minimumChange, style: byteStyle)).")
                            .foregroundStyle(.secondary)
                    }
                    if !grew.isEmpty {
                        section("Grew", total: grew.reduce(0) { $0 + $1.delta }) {
                            ForEach(grew) { GrowthRow(change: $0, report: report, maxDelta: maxDelta, showsSizes: true) }
                        }
                    }
                    if !shrank.isEmpty {
                        section("Shrank", total: shrank.reduce(0) { $0 + $1.delta }) {
                            ForEach(shrank) { GrowthRow(change: $0, report: report, maxDelta: maxDelta, showsSizes: true) }
                        }
                    }
                    newLargeFiles(report)
                    GrowthFootnotes(report: report)
                    Text("Folders that changed by \(ByteFormat.string(GrowthAnalyzer.minimumChange, style: byteStyle)) or more, compared only where both scans looked. A folder is left out when the folders listed inside it explain its change.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .scrollContentBackground(.hidden)
        } else {
            ContentUnavailableView("No changes to show yet", systemImage: "chart.line.uptrend.xyaxis",
                                   description: Text("After two scans of the same places, this shows which folders grew or shrank in between."))
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, total: Int64, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                Text((total >= 0 ? "+" : "−") + ByteFormat.string(abs(total), style: byteStyle))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            content()
        }
    }

    @ViewBuilder
    private func newLargeFiles(_ report: GrowthReport) -> some View {
        if !report.newLargeFiles.isEmpty {
            let maxSize = report.newLargeFiles.map(\.allocatedSize).max() ?? 1
            VStack(alignment: .leading, spacing: 10) {
                Text("New Large Files").font(.headline)
                Text("Files of \(ByteFormat.string(500_000_000, style: byteStyle)) or more created since the earlier scan.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(report.newLargeFiles) { file in
                    BarListRow(title: file.name, subtitle: locationCaption(file),
                               value: ByteFormat.string(file.allocatedSize, style: byteStyle),
                               fraction: Double(file.allocatedSize) / Double(max(maxSize, 1)), color: Theme.increase,
                               iconPath: file.path)
                        .help(file.path)
                        .contextMenu { RecordContextMenu(records: [file]) }
                }
            }
        }
    }
}
