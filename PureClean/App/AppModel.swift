import AppKit
import Foundation
import Observation
import PureCleanKit

/// Composition root. Owns the local store and every feature model. All production models are
/// connected to real services; there is no demo data path.
@Observable
final class AppModel {
    let settings: AppSettings
    /// Folder grants (App Sandbox); every check passes in unsigned builds, which run unsandboxed.
    /// Folder grants (App Sandbox). A `var` so hosted tests can use a sandboxed stand-in.
    var access: FolderAccess
    /// Full Disk Access status, refreshed when PureClean becomes active.
    let privacy = PrivacyAccess()
    let databaseURL: URL
    private(set) var store: LocalStore?
    var startupError: String?
    var recoveryNotice: String?
    /// Record shown in the File Info sheet.
    var inspectedRecord: FileRecord?

    let scan: ScanModel
    let explorer: ExplorerModel
    let apps: AppsModel
    let smartClean: SmartCleanModel
    let cleanup: CleanupCoordinator
    let history: HistoryModel
    let duplicates: DuplicatesModel
    let developer: DeveloperModel
    let performance: PerformanceModel
    /// The yearly subscription; required only in Mac App Store copies.
    let subscription: SubscriptionModel
    /// Free space on the startup disk (menu bar item, low-space warning).
    let diskSpace: DiskSpaceMonitor

    /// The section the main window shows next time it appears (menu bar panel, notifications).
    var pendingSection: SidebarItem?
    /// Folders, disks or files dropped on the window or the Dock icon, waiting for the main window
    /// to be ready (after launch, the subscribe screen or folder access).
    var droppedURLs: [URL] = []
    /// A dropped folder or disk the last scan doesn't show: asks whether to scan it.
    var scanOffer: ScanOffer?
    /// Why a drop shows nothing (a file outside the last scan, an excluded folder…).
    var dropNotice: String?
    /// Access an action is waiting for (shown as one sheet instead of an Open panel mid-task).
    var accessNeed: AccessNeed?
    /// The setup screen (disk access, Full Disk Access) stays until the user continues. Shown at
    /// a launch without access; 1.0 users who already granted their home folder never see it.
    var setupPending = false
    /// The dropped folder to open in Storage Explorer when the scan it started finishes.
    @ObservationIgnored var explorerPathAfterScan: String?
    /// The History tab to show (the Overview's "See All Changes" opens Changes).
    var historyTab = HistoryView.Tab.cleanups
    /// Opens (or brings forward) the main window; captured from a SwiftUI view's environment.
    @ObservationIgnored var openMainWindow: (() -> Void)?
    /// macOS started PureClean as a login item: it stays in the menu bar without opening a window.
    @ObservationIgnored var launchedAtLogin = false
    /// Whether the main window is open.
    private(set) var mainWindowIsOpen = false

    /// `true` when the process hosts unit tests: uses a temporary database and never touches the
    /// user's real PureClean data.
    let isHostingTests: Bool
    /// DEBUG-only demo mode (`-PureCleanDemo YES`, promotional screenshots): mock data in a throwaway
    /// database and settings domain. Always `false` in Release builds.
    let isDemo: Bool
    /// Demo mode: `true` once the mock content is installed (pages wait for it).
    var demoReady = false

    init() {
        isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let defaults: UserDefaults
        #if DEBUG
        isDemo = DemoContent.isRequested
        #else
        isDemo = false
        #endif
        if isDemo {
            #if DEBUG
            defaults = UserDefaults(suiteName: "com.openappbox.PureMac.demo") ?? .standard
            settings = AppSettings(defaults: defaults)
            settings.hasCompletedOnboarding = true
            settings.scanEntireDataVolume = true   // matches the demo's whole-disk scan
            access = FolderAccess(defaults: defaults, isRequired: false)
            databaseURL = DemoContent.databaseURL
            #else
            fatalError("Demo mode is DEBUG-only")
            #endif
        } else if isHostingTests {
            // One suite, emptied at the start of every run: a clean slate without leaving a new
            // preferences file behind for each run.
            let suite = "com.openappbox.PureMac.tests"
            UserDefaults.standard.removePersistentDomain(forName: suite)
            defaults = UserDefaults(suiteName: suite) ?? .standard
            settings = AppSettings(defaults: defaults)
            access = FolderAccess(defaults: defaults, isRequired: false)
            databaseURL = FileManager.default.temporaryDirectory.appendingPathComponent("PureCleanHostedTests-\(UUID().uuidString).sqlite")
        } else {
            defaults = .standard
            settings = AppSettings()
            access = FolderAccess()
            #if DEBUG
            // `-PureCleanDatabase <path>`: open another scan database (for checking screens against a
            // prepared scan without touching the real one). DEBUG builds only.
            let override = UserDefaults.standard.string(forKey: "PureCleanDatabase").map { URL(fileURLWithPath: $0) }
            #else
            let override: URL? = nil
            #endif
            databaseURL = override ?? (try? LocalStore.defaultURL())
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("PureClean.sqlite")
        }
        scan = ScanModel()
        explorer = ExplorerModel()
        apps = AppsModel()
        smartClean = SmartCleanModel()
        cleanup = CleanupCoordinator()
        history = HistoryModel()
        duplicates = DuplicatesModel()
        developer = DeveloperModel()
        performance = PerformanceModel()
        subscription = SubscriptionModel(required: !isHostingTests && !isDemo && StoreOrigin.requiresSubscription)
        diskSpace = DiskSpaceMonitor(settings: settings, defaults: defaults)

        do {
            let store = try LocalStore(url: databaseURL)
            self.store = store
            if let aside = store.recoveredCorruptFile {
                recoveryNotice = String(localized: "PureClean's local database could not be read and was recreated. The old file was kept at \(aside).")
            }
        } catch {
            startupError = String(localized: "PureClean could not open its local database: \(error.localizedDescription)")
        }
        scan.attach(app: self)
        explorer.attach(app: self)
        apps.attach(app: self)
        smartClean.attach(app: self)
        cleanup.attach(app: self)
        history.attach(app: self)
        duplicates.attach(app: self)
        developer.attach(app: self)
        subscription.start()
        setupPending = access.isRequired && !access.hasHomeAccess
        #if DEBUG
        // `-PureCleanShowSetup YES`: show the setup screen anyway (screenshots, checks).
        if UserDefaults.standard.bool(forKey: "PureCleanShowSetup") { setupPending = true }
        #endif
        privacy.start(homeGranted: { [weak self] in self?.access.hasHomeAccess ?? false })
        if !isHostingTests { diskSpace.start() }
    }

    /// Shows the main window, optionally on a section, and brings PureClean (and its Dock icon)
    /// forward. Used by the menu bar panel, notifications and Dock drops.
    func showMain(section: SidebarItem? = nil) {
        if let section { pendingSection = section }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        openMainWindow?()
    }

    func mainWindowDidAppear() {
        mainWindowIsOpen = true
        NSApp.setActivationPolicy(.regular)
    }

    /// Living in the menu bar, PureClean has no Dock icon while its window is closed.
    func mainWindowDidDisappear() {
        mainWindowIsOpen = false
        if settings.showMenuBarItem { NSApp.setActivationPolicy(.accessory) }
    }

    /// Turns the menu bar item on or off (Settings, or dragging it out of the menu bar). Turned off
    /// with the window closed, PureClean would be unreachable, so the window opens.
    func setMenuBarItem(_ shown: Bool) {
        guard settings.showMenuBarItem != shown else { return }
        settings.showMenuBarItem = shown
        if !shown {
            NSApp.setActivationPolicy(.regular)
            if !mainWindowIsOpen { showMain() }
        }
    }

    /// The first appearance of the main window after a login launch: PureClean stays in the menu bar.
    func shouldHideWindowAfterLoginLaunch() -> Bool {
        guard launchedAtLogin else { return false }
        launchedAtLogin = false
        return settings.showMenuBarItem
    }

    /// Refreshes every view of the filesystem after a cleanup or restore.
    func cleanupDidFinish(_ result: CleanupResult) async {
        await history.reload()
        // Update the scan index in place, so every folder above a removed item shrinks now.
        let moved = result.outcomes.filter { $0.status == .movedToTrash }
            .map { IndexChange(path: $0.path, allocatedSize: $0.allocatedSize, logicalSize: $0.logicalSize) }
        await adjustIndex(moved, restoring: false)
        if smartClean.evaluation != nil { await smartClean.analyze() }
        await apps.refreshAfterCleanup()
        if developer.loadedAt != nil {
            developer.selection = []
            await developer.load()
        }
        await scan.reload()
        diskSpace.refresh()
    }

    /// After Undo put a cleanup's items back (the index and History are already updated).
    func refreshAfterUndo() async {
        if smartClean.evaluation != nil { await smartClean.analyze() }
        await apps.refreshAfterCleanup()
        if developer.loadedAt != nil {
            developer.selection = []
            await developer.load()
        }
        diskSpace.refresh()
    }

    /// Applies removals or a Put Back to the latest browsable scan index and refreshes the Explorer.
    /// Number of exclusions (shown in Settings' sidebar).
    var exclusionCount = 0

    func refreshExclusionCount() async {
        exclusionCount = (try? await store?.exclusions().count) ?? 0
    }

    func adjustIndex(_ changes: [IndexChange], restoring: Bool) async {
        guard !changes.isEmpty, let store, let session = try? await store.latestBrowsableSession() else { return }
        _ = try? await (restoring ? store.applyRestore(sessionID: session.id, changes: changes)
                                  : store.applyRemoval(sessionID: session.id, changes: changes))
        await explorer.indexDidChange()
    }

    /// Plans moving user-selected files (Storage Explorer) to the Trash and opens the review.
    func reviewUserSelection(_ paths: [String]) {
        Task {
            let policy = await safetyPolicy()
            let sizes = await DirectorySizer.measureAll(paths)
            let (candidates, rejected) = CleanupPlanner.userSelectionCandidates(paths: paths, policy: policy, sizes: sizes)
            let plan = CleanupPlanner.plan(mode: .userFiles, title: String(localized: "Selected items"), selected: candidates)
            cleanup.present(plan, rejected: rejected)
        }
    }

    /// Ownership-safety policy for the current user, including PureClean's own data folder and the
    /// user's cleanup exclusions.
    func safetyPolicy() async -> SafetyPolicy {
        let exclusions = (try? await store?.exclusions(scope: .cleanup).map(\.path)) ?? []
        return SafetyPolicy.forCurrentUser(ownDataDirectory: databaseURL.deletingLastPathComponent(), userExclusions: exclusions)
    }

    func bootstrap() async {
        guard let store else { return }
        try? await store.markInterruptedSessions()
        try? await store.markInterruptedOperations()
        await scan.reload()
        await history.reload()
    }
}
