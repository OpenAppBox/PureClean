import PureCleanKit
import SwiftUI

/// The permissions PureClean uses, asked for in one place: shown at a launch without access, in
/// place of every page, until the user continues. Settings → Permissions shows the same states later.
struct SetupView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScreenScaffold(item: .overview) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    IconTile(symbol: "checklist", gradient: .tile(SidebarItem.overview.hue), size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Set up PureClean").font(.system(size: 28, weight: .bold, design: .rounded))
                        Text("Two permissions, each asked once. You can change them later in Settings → Permissions.")
                            .foregroundStyle(.secondary)
                    }
                }
                .entrance()
                DiskAccessCard().entrance(0.08)
                FullDiskAccessCard().entrance(0.16)
                HStack(alignment: .center) {
                    Text("PureClean reads only names, sizes and dates, and never moves anything without your review.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 20)
                    Button {
                        app.setupPending = false
                    } label: { Label("Continue", systemImage: "arrow.right") }
                        .buttonStyle(.glow(Theme.brandBlue))
                        .controlSize(.large)
                        .disabled(!app.access.hasHomeAccess)
                        .keyboardShortcut(app.access.hasHomeAccess ? .defaultAction : nil)
                }
                .entrance(0.24)
            }
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: app.access.granted) { _, _ in app.privacy.refresh() }
    }
}

/// One permission: icon, what it's for, its state, and the button that changes it.
private struct PermissionCard<Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let allowed: Bool
    var stateText: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        GlassCard(padding: 20, tint: tint) {
            HStack(alignment: .top, spacing: 16) {
                IconTile(symbol: symbol, gradient: .tile(tint), size: 40)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(title).font(.title3.weight(.semibold))
                        if allowed {
                            StatusChip(level: .good, text: String(localized: "Allowed"))
                        } else if let stateText {
                            StatusChip(level: .attention, text: stateText)
                        }
                    }
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) { actions }
                        .padding(.top, 2)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct DiskAccessCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let coverage = app.access.coverage
        PermissionCard(symbol: "internaldrive.fill", tint: Theme.brandBlue,
                       title: "Your Mac’s disk",
                       detail: coverage == .disk
                           ? "Your home folder, entire-disk scans and moving apps you uninstall to the Trash."
                           : "Lets PureClean measure your home folder, scan the entire disk and move apps you uninstall to the Trash. In the next window your disk is already open: just click Allow Access.",
                       allowed: coverage == .disk,
                       stateText: coverage == .homeOnly ? String(localized: "Home folder only") : nil) {
            if coverage != .disk {
                Button(coverage == .homeOnly ? "Allow Whole Disk…" : "Allow Access…") { app.access.requestDisk() }
                    .buttonStyle(.glow(Theme.brandBlue))
                    .keyboardShortcut(coverage == .none ? .defaultAction : nil)
            }
            if coverage == .none {
                Button("Only my home folder") { app.access.requestHome() }
                    .buttonStyle(.link)
            }
        }
    }
}

struct FullDiskAccessCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let allowed = app.privacy.fullDiskAccess == .granted
        PermissionCard(symbol: "lock.shield.fill", tint: Theme.series[6],
                       title: "Full Disk Access (recommended)",
                       detail: "Stops macOS from asking about Desktop, Documents, Downloads and Photos one by one, and lets scans measure Mail, Messages and other apps’ data. Turn on PureClean in the list, then come back. macOS may ask you to quit and reopen PureClean.",
                       allowed: allowed) {
            if !allowed {
                Button("Open System Settings…") { SystemActions.openFullDiskAccessSettings() }
                    .buttonStyle(.glow(.secondary, prominent: false))
            }
        }
    }
}

/// Shown when an action needs access it doesn't have yet: says what and why, then one Open panel.
struct AccessNeedSheet: View {
    @Environment(AppModel.self) private var app
    let need: AccessNeed

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: need.kind == .disk ? "internaldrive.fill" : "folder.fill", gradient: .tile(Theme.brandBlue), size: 40)
                Text(title).font(.title2.weight(.bold)).fixedSize(horizontal: false, vertical: true)
            }
            Text(need.purpose).font(.headline)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Not Now", role: .cancel) { app.accessNeed = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Allow Access…") { app.grant(need) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private var title: String {
        switch need.kind {
        case .disk: String(localized: "PureClean needs access to your Mac’s disk")
        case .folder(let path): String(localized: "PureClean needs access to “\(FileManager.default.displayName(atPath: path))”")
        }
    }

    private var detail: LocalizedStringKey {
        switch need.kind {
        case .disk: "One permission covers scanning the entire disk and moving apps you uninstall to the Trash, so you’re asked only once. In the next window your disk is already open: just click Allow Access."
        case .folder: "macOS lets PureClean see only the places you choose. In the next window the folder is already open: just click Allow Access."
        }
    }
}
