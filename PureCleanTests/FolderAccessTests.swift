import Foundation
import Testing
@testable import PureClean

/// Folder grants survive a launch while their external disk isn't connected.
@MainActor
@Suite("Folder access")
struct FolderAccessTests {
    /// A pretend system: a bookmark's data is the path it points to, or "corrupt".
    final class FakeDisks {
        var mounted: Set<String> = ["/"]
        var missing: Set<String> = []

        var system: BookmarkSystem {
            BookmarkSystem(
                resolve: { [unowned self] data in
                    let path = String(decoding: data, as: UTF8.self)
                    if path == "corrupt" { throw CocoaError(.fileReadCorruptFile) }
                    let onDisk = FolderAccess.isOnDisconnectedVolume(path, mounted: self.mounted)
                    if onDisk || self.missing.contains(path) { throw CocoaError(.fileNoSuchFile) }
                    return (URL(fileURLWithPath: path), false)
                },
                makeBookmark: { Data($0.path.utf8) },
                startAccess: { _ in true },
                stopAccess: { _ in },
                mountedVolumes: { [unowned self] in self.mounted }
            )
        }
    }

    private func defaults(with bookmarks: [String: String]) -> (UserDefaults, String) {
        let suite = "com.openappbox.PureMac.tests.folderaccess.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(bookmarks.mapValues { Data($0.utf8) }, forKey: "folderAccessBookmarks")
        return (defaults, suite)
    }

    private func storedPaths(_ defaults: UserDefaults) -> Set<String> {
        Set((defaults.dictionary(forKey: "folderAccessBookmarks") ?? [:]).keys)
    }

    @Test func disconnectedDriveKeepsItsGrant() {
        let disks = FakeDisks()
        let (defaults, suite) = defaults(with: ["/Volumes/Backup/Photos": "/Volumes/Backup/Photos", "/Users/me": "/Users/me"])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let access = FolderAccess(defaults: defaults, isRequired: true, system: disks.system)

        #expect(access.granted == ["/Users/me"])
        #expect(access.offline == ["/Volumes/Backup/Photos"])
        #expect(storedPaths(defaults) == ["/Volumes/Backup/Photos", "/Users/me"])
        #expect(!access.hasAccess(to: "/Volumes/Backup/Photos/2024"))
    }

    @Test func mountingTheDriveActivatesItsGrant() {
        let disks = FakeDisks()
        let (defaults, suite) = defaults(with: ["/Volumes/Backup": "/Volumes/Backup"])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let access = FolderAccess(defaults: defaults, isRequired: true, system: disks.system)
        #expect(access.offline == ["/Volumes/Backup"])

        disks.mounted.insert("/Volumes/Other")
        access.reconnectOffline()
        #expect(access.offline == ["/Volumes/Backup"])   // another disk: still waiting

        disks.mounted.insert("/Volumes/Backup")
        access.reconnectOffline()
        #expect(access.offline.isEmpty)
        #expect(access.granted == ["/Volumes/Backup"])
        #expect(access.hasAccess(to: "/Volumes/Backup/Projects"))
    }

    @Test func goneOrUnreadableGrantsAreDropped() {
        let disks = FakeDisks()
        disks.mounted.insert("/Volumes/Work")
        disks.missing = ["/Users/me/Old", "/Volumes/Work/Deleted"]
        let (defaults, suite) = defaults(with: [
            "/Users/me/Old": "/Users/me/Old",                 // deleted folder on the startup disk
            "/Volumes/Work/Deleted": "/Volumes/Work/Deleted", // deleted folder on a connected drive
            "/Volumes/Gone/Data": "corrupt",                  // unreadable, even though offline
        ])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let access = FolderAccess(defaults: defaults, isRequired: true, system: disks.system)

        #expect(access.granted.isEmpty)
        #expect(access.offline.isEmpty)
        #expect(storedPaths(defaults).isEmpty)
    }

    @Test func revokingAnOfflineGrantForgetsIt() {
        let disks = FakeDisks()
        let (defaults, suite) = defaults(with: ["/Volumes/Backup": "/Volumes/Backup"])
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let access = FolderAccess(defaults: defaults, isRequired: true, system: disks.system)

        access.revoke("/Volumes/Backup")

        #expect(access.offline.isEmpty)
        #expect(storedPaths(defaults).isEmpty)
        disks.mounted.insert("/Volumes/Backup")
        access.reconnectOffline()
        #expect(access.granted.isEmpty)
    }

    @Test func onlyPathsUnderVolumesCountAsDisconnected() {
        let mounted: Set<String> = ["/", "/Volumes/Data"]
        #expect(FolderAccess.isOnDisconnectedVolume("/Volumes/Backup", mounted: mounted))
        #expect(FolderAccess.isOnDisconnectedVolume("/Volumes/Backup/a/b", mounted: mounted))
        #expect(!FolderAccess.isOnDisconnectedVolume("/Volumes/Data/a", mounted: mounted))
        #expect(!FolderAccess.isOnDisconnectedVolume("/Volumes", mounted: mounted))
        #expect(!FolderAccess.isOnDisconnectedVolume("/Users/me", mounted: mounted))
    }
}
