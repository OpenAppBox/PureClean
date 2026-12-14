import PureCleanKit
import SwiftUI

/// Review → confirm → progress → result, for every destructive action in PureClean.
struct CleanupReviewSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.byteStyle) private var byteStyle
    let plan: CleanupPlan
    @State private var confirming = false
    @State private var showSpaceNote = false
    /// Groups opened to show their items. All of them with Settings → General → Show details.
    @State private var openGroups: Set<String> = []
    @State private var openedForDetails = false
    /// Items the user unticked in this review; they stay where they are.
    @State private var excluded: Set<CleanupCandidate.ID> = []

    var body: some View {
        let coordinator = app.cleanup
        VStack(alignment: .leading, spacing: 14) {
            switch coordinator.stage {
            case .review: review
            case .running(let done, let total): running(done: done, total: total)
            case .finished(let result): CleanupResultView(result: result)
            }
        }
        .padding(24)
        .frame(width: 780, height: 600)
        .background(AuroraBackdrop(hue: SidebarItem.smartClean.hue, intensity: 0.6))
        .interactiveDismissDisabled(coordinator.isRunning)
    }

    // MARK: Review

    private var isUninstall: Bool { plan.mode == .uninstallKeepData || plan.mode == .uninstallComplete }

    /// The plan minus anything the user unticked here.
    private var included: CleanupPlan {
        var filtered = plan
        filtered.items = plan.items.filter { !excluded.contains($0.id) }
        return filtered
    }

    /// Anything beyond data that rebuilds itself is chosen: ask once more before moving.
    private var needsConfirmation: Bool { included.items.contains { !$0.isRoutine } }

    /// Items that rebuild themselves, one row per category (per app for uninstalls).
    private struct ItemGroup: Identifiable {
        let id: String
        let symbol: String
        let color: Color
        let items: [CleanupCandidate]
        var bytes: Int64 { items.reduce(0) { $0 + $1.allocatedSize } }
        /// The reason, when every item in the group shares it.
        var sharedReason: String? {
            let reasons = Set(items.map(\.reason))
            return reasons.count == 1 ? reasons.first : nil
        }
    }

    private var routineGroups: [ItemGroup] {
        let grouped = Dictionary(grouping: plan.items.filter(\.isRoutine)) {
            isUninstall ? ($0.relatedAppName ?? $0.category.displayName) : $0.category.displayName
        }
        return grouped.map { key, items in
            ItemGroup(id: key, symbol: isUninstall ? "app.fill" : items[0].category.symbolName, color: items[0].category.tint,
                  items: items.sorted { $0.allocatedSize > $1.allocatedSize })
        }
        .sorted { $0.bytes > $1.bytes }
    }

    private var carefulItems: [CleanupCandidate] { plan.items.filter { !$0.isRoutine } }

    private var review: some View {
        let chosen = included
        let careful = carefulItems
        let groups = routineGroups
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                IconTile(symbol: "checklist", gradient: .tile(SidebarItem.smartClean.hue), size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Review: \(plan.title)").font(.system(size: 22, weight: .bold, design: .rounded)).lineLimit(1)
                    Text(plan.mode.displayName).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    RollingText(text: ByteFormat.string(chosen.identifiedAllocatedBytes, style: byteStyle), font: .metric(26))
                    Text("\(chosen.items.count) of \(plan.items.count) items").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Text(!careful.isEmpty
                 ? "Everything checked moves to the Trash, where you can put it back until you empty it. Nothing is permanently deleted. Untick anything you want to keep."
                 : isUninstall
                 ? "Each app moves to the Trash with its caches, logs and saved window state, and you can undo."
                 : "These rebuild themselves when needed. Everything moves to the Trash, and you can undo.")
                .foregroundStyle(.secondary)
                .lineLimit(8)
            if plan.items.contains(where: { $0.warning != nil }) {
                NoticeView(tone: .warning, title: "Some items hold important data", message: "Read the warnings below before continuing.")
            }
            List {
                if !careful.isEmpty {
                    Section {
                        ForEach(careful) { item in detailedRow(item) }
                    } header: {
                        if !groups.isEmpty { Text("Check these") }
                    }
                }
                if !groups.isEmpty {
                    Section {
                        ForEach(groups) { group in
                            DisclosureGroup(isExpanded: Binding(
                                get: { openGroups.contains(group.id) },
                                set: { if $0 { openGroups.insert(group.id) } else { openGroups.remove(group.id) } })) {
                                ForEach(group.items) { item in
                                    if app.settings.showDetails { detailedRow(item) } else { compactRow(item) }
                                }
                            } label: {
                                groupRow(group)
                            }
                        }
                    } header: {
                        if !careful.isEmpty { Text(isUninstall ? "Apps and their caches" : "Rebuild themselves") }
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .scrollContentBackground(.hidden)
            .onAppear {
                guard !openedForDetails else { return }
                openedForDetails = true
                if app.settings.showDetails { openGroups = Set(groups.map(\.id)) }
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            if !app.cleanup.rejected.isEmpty {
                DisclosureGroup("\(app.cleanup.rejected.count) items were not included for safety reasons") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(app.cleanup.rejected, id: \.path) { item in
                                Text("\(abbreviate(item.path)) — \(item.reason)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxHeight: 80)
                }
            }
            HStack(spacing: 12) {
                Menu {
                    Button("Copy Dry-Run Plan") {
                        SystemActions.copyToPasteboard(chosen.dryRunReport { ByteFormat.string($0, style: byteStyle) })
                    }
                    if !excluded.isEmpty {
                        Button("Include All") { excluded = [] }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
                .accessibilityLabel("More")
                Button { showSpaceNote = true } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless)
                    .help(Self.spaceNote)
                    .accessibilityLabel(Self.spaceNote)
                    .popover(isPresented: $showSpaceNote) {
                        Text(Self.spaceNote).padding(14).frame(width: 300).fixedSize(horizontal: false, vertical: true)
                    }
                Spacer()
                Button("Cancel", role: .cancel) { app.cleanup.dismiss() }
                    .keyboardShortcut(.cancelAction)
                Group {
                    if needsConfirmation {
                        Button("Move \(chosen.items.count) Items to Trash…") { confirming = true }
                    } else {
                        Button("Move to Trash") { app.cleanup.confirm(included) }
                    }
                }
                .buttonStyle(.glow(SidebarItem.smartClean.hue))
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.items.isEmpty || app.cleanup.isRunning)
            }
        }
        .confirmationDialog("Move \(chosen.items.count) items to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { app.cleanup.confirm(included) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(ByteFormat.string(chosen.identifiedAllocatedBytes, style: byteStyle)) identified. Each item is checked again right before it is moved; anything that changed is skipped.")
        }
    }

    static let spaceNote: LocalizedStringKey = "Freed space depends on emptying the Trash. APFS clones, hard links and local snapshots can make the actual change smaller than the identified size."

    private func isIncluded(_ item: CleanupCandidate) -> Binding<Bool> {
        Binding(get: { !excluded.contains(item.id) },
                set: { on in if on { excluded.remove(item.id) } else { excluded.insert(item.id) } })
    }

    private func displayName(_ item: CleanupCandidate) -> String {
        item.relatedAppName.map { "\($0) — \(item.name)" } ?? item.name
    }

    /// One row for a whole group; its checkbox shows a mixed state when only some items are chosen.
    private func groupRow(_ group: ItemGroup) -> some View {
        HStack(spacing: 10) {
            Toggle(sources: group.items.map(isIncluded), isOn: \.self) { EmptyView() }
                .toggleStyle(.checkbox)
                .accessibilityLabel("Include \(group.id)")
            Image(systemName: group.symbol).foregroundStyle(group.color).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(group.id).fontWeight(.medium).lineLimit(1)
                    Text("\(group.items.count) items").font(.caption).foregroundStyle(.secondary)
                }
                if let reason = group.sharedReason {
                    Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            SizeText(group.items.filter { !excluded.contains($0.id) }.reduce(0) { $0 + $1.allocatedSize }).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    /// An item inside a group: name and size; path and reason on hover.
    private func compactRow(_ item: CleanupCandidate) -> some View {
        HStack(spacing: 8) {
            Toggle(isOn: isIncluded(item)) { EmptyView() }
                .toggleStyle(.checkbox)
                .accessibilityLabel("Include \(item.name)")
            FileIcon(path: item.path)
            Text(displayName(item)).lineLimit(1).truncationMode(.middle)
            Spacer()
            SizeText(item.allocatedSize).foregroundStyle(.secondary)
        }
        .opacity(excluded.contains(item.id) ? 0.45 : 1)
        .help("\(abbreviate(item.path))\n\(item.reason)")
        .contextMenu { itemMenu(item) }
    }

    /// An item that deserves a closer look: path, reason, impact and warning.
    private func detailedRow(_ item: CleanupCandidate) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle(isOn: isIncluded(item)) { EmptyView() }
                .toggleStyle(.checkbox)
                .accessibilityLabel("Include \(item.name)")
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    FileIcon(path: item.path)
                    Text(displayName(item)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    RiskBadge(risk: item.risk)
                    Spacer()
                    SizeText(item.allocatedSize).foregroundStyle(.secondary)
                }
                Text(abbreviate(item.path)).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(item.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let impact = item.regenerationImpact { Text("Impact: \(impact)").font(.caption).foregroundStyle(.secondary) }
                if let warning = item.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
            }
            .opacity(excluded.contains(item.id) ? 0.45 : 1)
        }
        .padding(.vertical, 2)
        .contextMenu { itemMenu(item) }
    }

    @ViewBuilder private func itemMenu(_ item: CleanupCandidate) -> some View {
        Button("Reveal in Finder") { SystemActions.revealInFinder([item.path]) }
        Button("Copy Path") { SystemActions.copyToPasteboard(item.path) }
    }

    private func running(done: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            HStack(spacing: 28) {
                ScannerCore(intensity: 0.8, cancelling: false) {
                    RollingText(text: "\(done)/\(total)", font: .hero(26))
                }
                .frame(width: 200, height: 200)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Moving items to the Trash…").font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("Each item is checked again right before it moves. Anything that changed is skipped.")
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(done), total: Double(max(total, 1))).tint(SidebarItem.smartClean.hue)
                }
            }
            Spacer()
            HStack {
                Spacer()
                Button("Stop After Current Item") { app.cleanup.cancelRunning() }
            }
        }
    }
}

struct CleanupResultView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.byteStyle) private var byteStyle
    let result: CleanupResult
    @State private var showDetails = false

    /// Something was skipped, failed or not recorded: the details open by themselves.
    private var hadProblems: Bool {
        result.failedCount > 0 || result.skippedCount > 0 || result.wasCancelled || result.journalProblem != nil
    }

    var body: some View {
        let coordinator = app.cleanup
        VStack(alignment: .leading, spacing: 12) {
            // A short result sits in the middle of the sheet; open details start at the top.
            if !showDetails { Spacer(minLength: 0) }
            HStack(spacing: 24) {
                CompletionBadge(fraction: Double(result.movedCount) / Double(max(result.outcomes.count, 1)),
                                success: !hadProblems)
                    .frame(width: 110, height: 110)
                VStack(alignment: .leading, spacing: 8) {
                    if hadProblems {
                        Text(result.wasCancelled ? "Stopped" : "Finished with issues")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        HStack(spacing: 24) {
                            StatBlock(value: ByteFormat.string(result.bytesMovedToTrash, style: byteStyle), label: "Size moved to Trash", tint: Theme.good)
                            StatBlock(value: "\(result.movedCount)", label: "Moved")
                            StatBlock(value: "\(result.skippedCount)", label: "Skipped", tint: result.skippedCount > 0 ? Theme.warning : nil)
                            StatBlock(value: "\(result.failedCount)", label: "Failed", tint: result.failedCount > 0 ? Theme.critical : nil)
                        }
                    } else if let message = coordinator.undoMessage {
                        // Undone: say what came back (and why something couldn't).
                        Text(message)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(app.history.messageIsWarning ? Theme.warning : .primary)
                    } else {
                        Text("\(ByteFormat.string(result.bytesMovedToTrash, style: byteStyle)) moved to the Trash")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("Changed your mind? Undo puts everything back where it was.")
                            .foregroundStyle(.secondary)
                    }
                    if hadProblems, let message = coordinator.undoMessage {
                        Label(message, systemImage: "arrow.uturn.backward.circle.fill")
                            .foregroundStyle(app.history.messageIsWarning ? Theme.warning : Theme.good)
                    }
                }
            }
            if let problem = result.journalProblem {
                NoticeView(tone: .warning, title: "History could not be saved completely",
                           message: LocalizedStringKey(problem.markdownEscaped))
            }
            DisclosureGroup("Details", isExpanded: $showDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    if let delta = result.observedFreeSpaceDelta {
                        Text("Observed free-space change: \((delta >= 0 ? "+" : "−") + ByteFormat.string(abs(delta), style: byteStyle))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Text("Items in the Trash still use disk space until you empty it. The observed free-space change also reflects other activity on your Mac, APFS snapshots and clones, so it can differ from the size moved.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(8)
                    List(result.outcomes) { outcome in
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: symbol(outcome.status)).foregroundStyle(color(outcome.status))
                                .accessibilityLabel(outcome.status.displayName)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(abbreviate(outcome.path)).lineLimit(1).truncationMode(.middle)
                                if let message = outcome.message { Text(message).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            SizeText(outcome.allocatedSize).foregroundStyle(.secondary)
                        }
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                    .frame(minHeight: 200)
                }
                .padding(.top, 6)
            }
            if result.outcomes.contains(where: { $0.protection == .privacy }) {
                PrivacyProtectedNote(context: .cleanup)
            }
            if result.outcomes.contains(where: { $0.protection == .appManagement }) {
                Button("Open App Management Settings") { SystemActions.openAppManagementSettings() }
            }
            Spacer(minLength: 0)
            HStack {
                if !result.undoRecords.isEmpty && coordinator.undoMessage == nil {
                    Button {
                        Task { await coordinator.undo() }
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(coordinator.isUndoing)
                }
                Button("Open Trash") { SystemActions.openTrash() }
                Spacer()
                Button("Done") { app.cleanup.dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { showDetails = hadProblems || app.settings.showDetails }
    }

    private func symbol(_ status: CleanupItemStatus) -> String {
        switch status {
        case .movedToTrash: "trash.circle.fill"
        case .skipped: "arrow.uturn.right.circle"
        case .failed: "xmark.circle.fill"
        case .restored: "arrow.uturn.backward.circle.fill"
        case .pending: "clock"
        }
    }

    private func color(_ status: CleanupItemStatus) -> Color {
        switch status {
        case .movedToTrash: .green
        case .skipped: .orange
        case .failed: .red
        case .restored, .pending: .secondary
        }
    }
}


/// Animated completion ring with a self-drawing checkmark and a one-time spark burst.
struct CompletionBadge: View {
    let fraction: Double
    let success: Bool
    @MotionReduced private var reduceMotion
    @State private var progress = 0.0
    @State private var burst = false

    var body: some View {
        let color = success ? Theme.good : Theme.warning
        ZStack {
            if !reduceMotion {
                ForEach(0..<12, id: \.self) { i in
                    Capsule()
                        .fill(i.isMultiple(of: 2) ? color : Theme.brandTeal)
                        .frame(width: 3, height: 10)
                        .offset(y: burst ? -78 : -40)
                        .opacity(burst ? 0 : 1)
                        .rotationEffect(.degrees(Double(i) * 30))
                }
            }
            Circle().stroke(Theme.track, lineWidth: 10)
            Circle()
                .trim(from: 0, to: progress * max(0.02, fraction))
                .stroke(AngularGradient(colors: [color.mix(with: .white, by: 0.2), color], center: .center),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.5), radius: 8)
            Image(systemName: success ? "checkmark" : "exclamationmark")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(color)
                .scaleEffect(progress > 0.9 ? 1 : 0.4)
                .opacity(progress > 0.5 ? 1 : 0)
        }
        .onAppear {
            if reduceMotion { progress = 1; return }
            withAnimation(.easeOut(duration: 0.9)) { progress = 1 }
            withAnimation(.easeOut(duration: 0.9).delay(0.7)) { burst = true }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.6), value: progress)
        .accessibilityLabel(success ? "Completed" : "Completed with issues")
    }
}
