import Foundation
import Observation
import PureCleanKit

/// Developer storage locations and simulators (inspect).
@Observable
final class DeveloperModel {
    /// Every location on the page, including project folders (node_modules, build output) from the last scan.
    private(set) var items: [DeveloperItem] = [] { didSet { rebuildSizes() } }
    private(set) var simulators: SimulatorSummary?
    private(set) var isLoading = false
    private(set) var loadedAt: Date?
    var selection: Set<String> = []
    var selectedItemID: DeveloperItem.ID?

    /// Sizes of every selectable path on the page (rebuilt once per load).
    private(set) var selectableSizes: [String: Int64] = [:]

    /// Grab-bag locations never chosen first or used to scale the list's bars (~/.cache holds many tools' caches).
    static let overlappingIDs: Set<String> = ["ml.xdg"]

    static func projectItemID(_ kind: ProjectFolderKind) -> String { "projects." + kind.rawValue }

    @ObservationIgnored private weak var app: AppModel?

    func attach(app: AppModel) { self.app = app }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        var found = await DeveloperStorageInspector().inspect()
        // The App Sandbox can't run `simctl`, so simulators are counted from CoreSimulator's files.
        simulators = await Task.detached(priority: .utility) { DeveloperStorageInspector.simulatorSummaryFromFiles() }.value
        var projectFolders: [ProjectFolderKind: [FileRecord]] = [:]
        if let store = app?.store, let session = try? await store.latestBrowsableSession() {
            // Found by name in the latest scan, confirmed by each tool's own file on disk. Folders inside
            // the locations above (DerivedData's package checkouts, the Cargo registry) are theirs.
            let records = (try? await store.directories(sessionID: session.id, named: ProjectFolderKind.allNames)) ?? []
            let roots = found.compactMap(\.path)
            projectFolders = await Task.detached(priority: .utility) {
                ProjectFolderFinder.classify(records, excludedRoots: roots)
            }.value
        }
        found += Self.projectItems(projectFolders)
        items = found
        if selectedItemID == nil || !items.contains(where: { $0.id == selectedItemID }) {
            selectedItemID = largestItem?.id
        }
        loadedAt = Date()
        isLoading = false
    }

    #if DEBUG
    func _demoSet(items: [DeveloperItem], simulators: SimulatorSummary?, projectFolders: [ProjectFolderKind: [FileRecord]]) {
        guard app?.isDemo == true else { return }
        self.simulators = simulators
        self.items = items + Self.projectItems(projectFolders)
        selectedItemID = largestItem?.id
        loadedAt = Date()
    }

    /// Tests only: locations without inspecting the disk.
    func _testSet(items: [DeveloperItem]) {
        self.items = items
    }
    #endif

    /// Each kind of project folder becomes one location, its folders the children.
    static func projectItems(_ folders: [ProjectFolderKind: [FileRecord]]) -> [DeveloperItem] {
        ProjectFolderKind.allCases.compactMap { kind in
            guard let records = folders[kind], !records.isEmpty else { return nil }
            let children = records.map { record in
                var size = SizeSummary()
                size.allocatedSize = record.allocatedSize
                size.logicalSize = record.logicalSize
                size.fileCount = record.fileCount
                size.newestModification = record.modified
                return DeveloperItem.Child(path: record.path, name: ((record.path as NSString).deletingLastPathComponent as NSString).lastPathComponent,
                                           size: size, modified: record.modified)
            }.sorted { $0.size.allocatedSize > $1.size.allocatedSize }
            var total = SizeSummary()
            total.allocatedSize = children.reduce(0) { $0 + $1.size.allocatedSize }
            total.logicalSize = children.reduce(0) { $0 + $1.size.logicalSize }
            let text = Self.text(for: kind)
            return DeveloperItem(id: projectItemID(kind), group: .projects, title: text.title, detail: text.detail,
                                 path: nil, size: total, risk: .review, warning: text.warning,
                                 handling: .selectChildren, children: children, toolCommandHint: text.hint)
        }
    }

    private static func text(for kind: ProjectFolderKind) -> (title: String, detail: String, warning: String?, hint: String?) {
        switch kind {
        case .nodeModules:
            (String(localized: "node_modules folders"),
             String(localized: "Packages installed into each JavaScript project, found by your last scan. A project needs them to run or build."),
             String(localized: "Remove a project’s node_modules only if you can reinstall its dependencies (npm install) — for example, for projects you no longer work on."),
             "npm install")
        case .rustTarget:
            (String(localized: "Rust build folders"),
             String(localized: "The target folder of each Rust project, found by your last scan. Cargo creates it again on the next build, which then takes longer."),
             nil, "cargo clean")
        case .pythonVenv:
            (String(localized: "Python virtual environments"),
             String(localized: "The .venv or venv folder of each Python project, with the packages installed into it, found by your last scan."),
             String(localized: "A removed environment has to be created again and its packages reinstalled, for example with pip install -r requirements.txt."),
             nil)
        case .cocoaPods:
            (String(localized: "CocoaPods Pods folders"),
             String(localized: "Pods installed into each Xcode project, found by your last scan. Running pod install puts them back."),
             nil, "pod install")
        case .swiftPMBuild:
            (String(localized: "Swift package build folders"),
             String(localized: "The .build folder of each Swift package, found by your last scan. Swift creates it again on the next build, which then takes longer."),
             nil, "swift package clean")
        }
    }

    // MARK: Derived

    var selectedItem: DeveloperItem? {
        guard let selectedItemID else { return nil }
        return items.first { $0.id == selectedItemID }
    }

    /// The largest location the user can act on (falls back to the largest of all).
    private var largestItem: DeveloperItem? {
        let candidates = items.filter { !Self.overlappingIDs.contains($0.id) }
        let actionable = candidates.filter { if case .inspectOnly = $0.handling { false } else { true } }
        return (actionable.isEmpty ? candidates : actionable).max { ($0.size?.allocatedSize ?? 0) < ($1.size?.allocatedSize ?? 0) }
    }

    /// Locations inside another listed location (the Hugging Face cache inside ~/.cache): their
    /// bytes are already in the outer one.
    var nestedIDs: Set<String> {
        let paths = items.compactMap(\.path)
        return Set(items.filter { item in
            guard let path = item.path else { return false }
            return paths.contains { PathTools.isStrictlyInside(path, $0) }
        }.map(\.id))
    }

    /// Total per group, largest first; nested locations are not counted twice.
    var groupTotals: [(group: DeveloperItem.Group, bytes: Int64)] {
        var totals: [DeveloperItem.Group: Int64] = [:]
        let nested = nestedIDs
        for item in items where !nested.contains(item.id) {
            totals[item.group, default: 0] += item.size?.allocatedSize ?? 0
        }
        return totals.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
    }

    private func rebuildSizes() {
        var sizes: [String: Int64] = [:]
        for item in items {
            switch item.handling {
            case .selectItem: if let path = item.path { sizes[path] = item.size?.allocatedSize ?? 0 }
            case .selectChildren: for child in item.children { sizes[child.path] = child.size.allocatedSize }
            case .inspectOnly: break
            }
        }
        selectableSizes = sizes
    }

    /// Bytes of the selection; a path inside another selected path (the Hugging Face cache inside
    /// ~/.cache) is counted once, as the review will plan it.
    var selectedBytes: Int64 {
        let paths = PathTools.removingNested(Array(selection))
        return paths.reduce(0) { $0 + (selectableSizes[$1] ?? 0) }
    }

    /// Low-risk, regenerable locations (build data, package caches) that can be selected as a whole.
    var regenerablePaths: [String] {
        items.compactMap { item in
            guard item.risk == .low, case .selectItem = item.handling, let path = item.path, (item.size?.allocatedSize ?? 0) > 0 else { return nil }
            return path
        }
    }

    // MARK: Selection

    /// How much of `item` is selected: its children, or the whole folder.
    func selectionState(of item: DeveloperItem) -> (selected: Int, total: Int, bytes: Int64) {
        switch item.handling {
        case .selectItem:
            guard let path = item.path else { return (0, 0, 0) }
            let on = selection.contains(path)
            return (on ? 1 : 0, 1, on ? item.size?.allocatedSize ?? 0 : 0)
        case .selectChildren:
            let chosen = item.children.filter { selection.contains($0.path) }
            return (chosen.count, item.children.count, chosen.reduce(0) { $0 + $1.size.allocatedSize })
        case .inspectOnly:
            return (0, 0, 0)
        }
    }

    /// The list checkbox: clears what is selected in `item`, or selects all of it.
    func toggleAll(_ item: DeveloperItem) {
        let paths = selectablePaths(of: item)
        if paths.contains(where: selection.contains) { selection.subtract(paths) } else { selection.formUnion(paths) }
    }

    func selectablePaths(of item: DeveloperItem) -> [String] {
        switch item.handling {
        case .selectItem: item.path.map { [$0] } ?? []
        case .selectChildren: item.children.map(\.path)
        case .inspectOnly: []
        }
    }

    /// Selects exactly the children of `item` not changed for `days` days (unknown dates are left out).
    func selectChildren(of item: DeveloperItem, unchangedFor days: Int) {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        selection.subtract(item.children.map(\.path))
        selection.formUnion(item.children.filter { ($0.modified ?? .distantFuture) < cutoff }.map(\.path))
    }

    func reviewSelection() {
        guard let app, !selection.isEmpty else { return }
        app.reviewUserSelection(Array(selection))
    }
}
