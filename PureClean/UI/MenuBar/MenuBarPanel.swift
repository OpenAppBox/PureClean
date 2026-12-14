import PureCleanKit
import SwiftUI

/// The panel under the menu bar item: the startup disk's free space, the last scan, the biggest
/// recent change, and shortcuts into PureClean. It shows and opens; it never cleans.
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.byteStyle) private var byteStyle
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            disk
            scanSummary
            Divider()
            Button { app.showMain(section: .smartClean) } label: {
                Text("Review What Can Be Freed").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            HStack {
                if app.scan.isBusy {
                    ProgressView().controlSize(.small)
                    Text("Scanning…").foregroundStyle(.secondary)
                } else {
                    Button("Scan Now") { app.scan.start() }
                        .disabled(app.store == nil || app.subscription.isLocked || !app.access.hasHomeAccess)
                }
                Spacer()
                Button("Open PureClean") { app.showMain() }
            }
            Divider()
            HStack {
                Button("Settings…") {
                    NSApp.activate()
                    openSettings()
                }
                Spacer()
                Button("Quit PureClean") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear {
            app.openMainWindow = { openWindow(id: "main") }
            app.diskSpace.refresh()
        }
    }

    private var disk: some View {
        let volume = app.diskSpace.volume
        let free = app.diskSpace.freeBytes ?? 0
        let total = volume?.totalCapacity ?? 0
        let low = free < app.settings.lowSpaceThreshold
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "internaldrive.fill").font(.title2).foregroundStyle(low ? Theme.warning : Theme.brandTeal)
                VStack(alignment: .leading, spacing: 1) {
                    Text(volume?.name ?? "Macintosh HD").font(.headline)
                    if total > 0 {
                        Text("\(ByteFormat.string(free, style: byteStyle)) free of \(ByteFormat.string(total, style: byteStyle))")
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            if total > 0 {
                ProgressView(value: Double(max(0, total - free)), total: Double(total))
                    .tint(low ? Theme.warning : Theme.brandTeal)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var scanSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let finished = app.scan.latestSession?.finishedAt {
                Text("Last scan: \(Self.relative.localizedString(for: finished, relativeTo: Date()))")
            } else {
                Text("Not scanned yet")
            }
            if let report = app.scan.weekGrowth, let change = report.biggestGrowth, change.delta >= 500_000_000 {
                Text("\(GrowthNames.title(for: change.path)) grew by \(ByteFormat.string(change.delta, style: byteStyle)) since \(report.baseline.startedAt.formatted(.dateTime.day().month()))")
            }
        }
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()
}
