import Foundation
import PureCleanKit
import Testing
@testable import PureClean

/// One grant for the startup disk, the setup states, and the access sheet that replaces Open
/// panels in the middle of a task.
@MainActor
@Suite("Permissions", .serialized)
struct PermissionsTests {
    /// A sandboxed `FolderAccess` over a pretend system: a bookmark's data is its path.
    private func sandboxedAccess(granting paths: [String]) -> (FolderAccess, String) {
        let suite = "com.openappbox.PureMac.tests.permissions.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(Dictionary(uniqueKeysWithValues: paths.map { ($0, Data($0.utf8)) }), forKey: "folderAccessBookmarks")
        let system = BookmarkSystem(
            resolve: { (URL(fileURLWithPath: String(decoding: $0, as: UTF8.self)), false) },
            makeBookmark: { Data($0.path.utf8) },
            startAccess: { _ in true },
            stopAccess: { _ in },
            mountedVolumes: { ["/"] }
        )
        return (FolderAccess(defaults: defaults, isRequired: true, system: system), suite)
    }

    @Test func diskGrantCoversTheStartupDiskOnly() {
        let (access, suite) = sandboxedAccess(granting: ["/"])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        #expect(access.hasAccess(to: PathTools.userHome + "/Documents"))
        #expect(access.hasAccess(to: "/Applications/Numbers.app"))
        #expect(access.hasAccess(to: PathTools.dataVolume))
        #expect(access.hasAccess(to: PathTools.dataVolume + "/Users"))
        #expect(access.hasAccess(to: "/Volumes"))
        // Other disks need their own grant.
        #expect(!access.hasAccess(to: "/Volumes/Backup"))
        #expect(!access.hasAccess(to: "/Volumes/Backup/Photos"))
        #expect(access.coverage == .disk)
    }

    @Test func coverageStates() {
        let home = PathTools.userHome
        let (none, s1) = sandboxedAccess(granting: [])
        let (homeOnly, s2) = sandboxedAccess(granting: [home, "/Volumes/Backup/Photos"])
        let (disk, s3) = sandboxedAccess(granting: ["/", home, "/Volumes/Backup/Photos"])
        defer { for suite in [s1, s2, s3] { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        #expect(none.coverage == .none)
        #expect(homeOnly.coverage == .homeOnly)
        #expect(disk.coverage == .disk)
        #expect(!homeOnly.hasAccess(to: "/Applications"))
        // The Permissions list shows folders and drives added one by one, not the disk or home.
        #expect(disk.otherGrants == ["/Volumes/Backup/Photos"])
        // Outside the sandbox everything is covered.
        #expect(FolderAccess(defaults: UserDefaults(suiteName: s1)!, isRequired: false).coverage == .disk)
    }

    @Test func askedForTheWholeDiskOnTheStartupDiskOnly() {
        #expect(AccessNeed.kind(for: "/Applications") == .disk)
        #expect(AccessNeed.kind(for: PathTools.dataVolume) == .disk)
        #expect(AccessNeed.kind(for: PathTools.userHome + "/Music") == .disk)
        #expect(AccessNeed.kind(for: "/Volumes/Backup/Photos") == .folder("/Volumes/Backup/Photos"))
    }

    @Test func entireDiskScanShowsTheSheetInsteadOfAPanel() async {
        let app = AppModel()
        await app.bootstrap()
        let (access, suite) = sandboxedAccess(granting: [PathTools.userHome])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        app.access = access
        app.settings.scanEntireDataVolume = true
        defer { app.settings.scanEntireDataVolume = false }

        app.scan.start()
        #expect(app.scan.phase == .idle)
        #expect(app.accessNeed?.kind == .disk)
        #expect(app.accessNeed?.purpose == String(localized: "Needed to scan the entire disk."))
    }

    @Test func folderOnAnotherDiskIsAskedForByItself() async {
        let app = AppModel()
        await app.bootstrap()
        let (access, suite) = sandboxedAccess(granting: ["/"])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        app.access = access
        app.settings.extraScanFolders = ["/Volumes/Backup/Photos"]
        defer { app.settings.extraScanFolders = [] }

        app.scan.start()
        #expect(app.scan.phase == .idle)
        #expect(app.accessNeed?.kind == .folder("/Volumes/Backup/Photos"))
    }

    @Test func actionContinuesOnceAllowed() async {
        let app = AppModel()
        await app.bootstrap()
        let (access, suite) = sandboxedAccess(granting: [PathTools.userHome])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        app.access = access
        var ran = 0
        #expect(!app.ensureAccess(to: ["/Applications"], purpose: "test") { ran += 1 })
        let need = try! #require(app.accessNeed)
        #expect(ran == 0)
        // The user allows the disk (here without the Open panel); the sheet's button continues.
        access.remember(URL(fileURLWithPath: "/", isDirectory: true))
        app.grant(need)
        #expect(ran == 1)
        #expect(app.accessNeed == nil)
        // Already allowed: no sheet, the caller goes on by itself.
        #expect(app.ensureAccess(to: ["/Applications"], purpose: "test") { ran += 1 })
        #expect(ran == 1)
    }

    @Test func setupIsShownOnlyWithoutAccess() {
        // Hosted tests run outside the sandbox: no setup screen.
        #expect(AppModel().setupPending == false)
    }
}
