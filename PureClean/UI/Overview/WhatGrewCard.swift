import PureCleanKit
import SwiftUI

/// The Overview's "What grew": the folders that explain how storage changed since an earlier scan.
struct WhatGrewCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.byteStyle) private var byteStyle
    let navigate: (SidebarItem) -> Void

    var body: some View {
        if let report = app.scan.growth {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Label("What Grew", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
                        Spacer()
                        GrowthPeriodPicker()
                    }
                    GrowthBaselineCaption(report: report)
                    let changes = Array(report.changes.prefix(6))
                    if changes.isEmpty {
                        Text("No folder changed by more than \(ByteFormat.string(GrowthAnalyzer.minimumChange, style: byteStyle)).")
                            .foregroundStyle(.secondary)
                    }
                    let maxDelta = changes.map { abs($0.delta) }.max() ?? 1
                    ForEach(Array(changes.enumerated()), id: \.element.id) { index, change in
                        GrowthRow(change: change, report: report, maxDelta: maxDelta, delay: Double(index) * 0.04)
                    }
                    GrowthFootnotes(report: report)
                    HStack(spacing: 14) {
                        LegendChip(color: Theme.increase, label: String(localized: "Grew"))
                        LegendChip(color: Theme.decrease, label: String(localized: "Shrank"))
                        Spacer()
                        Button("See All Changes") {
                            app.historyTab = HistoryView.Tab.changes
                            navigate(.history)
                        }
                        .buttonStyle(.link)
                    }
                }
            }
        }
    }
}

/// How far back to compare; remembered, and shared by the Overview and History.
struct GrowthPeriodPicker: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Picker("Compare with", selection: Binding(get: { app.settings.growthPeriod }, set: { period in
            app.settings.growthPeriod = period
            Task { await app.scan.reloadGrowth() }
        })) {
            Text("Previous Scan").tag(GrowthPeriod.sinceLastScan)
            Text("1 Week Ago").tag(GrowthPeriod.week)
            Text("1 Month Ago").tag(GrowthPeriod.month)
            Text("3 Months Ago").tag(GrowthPeriod.threeMonths)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .help("Which earlier scan to compare with")
    }
}

/// The real date of the scan compared with, never the period's.
struct GrowthBaselineCaption: View {
    let report: GrowthReport

    var body: some View {
        let date = report.baseline.startedAt.formatted(date: .long, time: .omitted)
        Group {
            if let cutoff = report.period.cutoff(from: Date()), report.baseline.startedAt > cutoff {
                Text("No scan is that old yet. Compared with your oldest scan of these places, from \(date).")
            } else {
                Text("Compared with your scan of \(date).")
            }
        }
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What PureClean itself removed in the period, and a note when the older scan had less detail.
struct GrowthFootnotes: View {
    let report: GrowthReport
    @Environment(\.byteStyle) private var byteStyle

    var body: some View {
        if report.trashedBytes > 0 {
            Label("PureClean moved \(ByteFormat.string(report.trashedBytes, style: byteStyle)) to the Trash in this period.", systemImage: "trash")
                .font(.caption).foregroundStyle(.secondary)
        }
        if report.limitedDetail {
            Label("The earlier scan recorded only top-level folders, so this comparison is less detailed. Later comparisons go deeper.", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One folder that grew or shrank; opens it in Storage Explorer.
struct GrowthRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.byteStyle) private var byteStyle
    let change: GrowthChange
    let report: GrowthReport
    let maxDelta: Int64
    var showsSizes = false
    var delay: Double = 0

    var body: some View {
        let delta = change.delta
        let canExplore = report.latest.hasIndex && change.after != nil
        VStack(alignment: .leading, spacing: 3) {
            Button {
                Task { await showInExplorer() }
            } label: {
                BarListRow(title: GrowthNames.title(for: change.path), subtitle: GrowthNames.location(for: change.path),
                           value: (delta >= 0 ? "+" : "−") + ByteFormat.string(abs(delta), style: byteStyle),
                           fraction: Double(abs(delta)) / Double(max(maxDelta, 1)),
                           color: delta >= 0 ? Theme.increase : Theme.decrease, iconPath: change.path, delay: delay)
            }
            .buttonStyle(.plain)
            .disabled(!canExplore)
            if showsSizes {
                Text("Then \(size(change.before)), now \(size(change.after))")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .help(help)
        .contextMenu {
            Button("Show in Storage Explorer") { Task { await showInExplorer() } }.disabled(!canExplore)
            Button("Reveal in Finder") { SystemActions.revealInFinder([change.path]) }
                .disabled(!FileManager.default.fileExists(atPath: change.path))
            Button("Copy Path") { SystemActions.copyToPasteboard(change.path) }
        }
    }

    private func size(_ bytes: Int64?) -> String {
        bytes.map { ByteFormat.string($0, style: byteStyle) }
            ?? String(localized: "under \(ByteFormat.string(GrowthAnalyzer.detailMinimum, style: byteStyle))")
    }

    private var help: String {
        let limit = ByteFormat.string(GrowthAnalyzer.detailMinimum, style: byteStyle)
        switch change.kind {
        case .appeared: return change.path + "\n" + String(localized: "Under \(limit) in the earlier scan: new, or too small to be recorded then.")
        case .fellBelow: return change.path + "\n" + String(localized: "Under \(limit) now: removed, or too small to be recorded.")
        case .grew, .shrank: return change.path
        }
    }

    private func showInExplorer() async {
        guard let store = app.store, let session = try? await store.latestBrowsableSession(),
              let record = try? await store.entry(sessionID: session.id, path: change.path), record.isContainer else { return }
        app.pendingSection = .explorer
        await app.explorer.open(record)
    }
}
