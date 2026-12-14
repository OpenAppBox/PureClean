import Foundation
import PureCleanKit
import Testing
@testable import PureClean

/// Folders, disks and files dropped on the window or the Dock icon.
@MainActor
@Suite("Drop a folder or disk", .serialized)
struct DropHandlingTests {
    /// A scanned folder with a subfolder, a large (indexed) file and a small (summarized) one.
    private func scannedApp() async throws -> (AppModel, String) {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("PureCleanDrop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let root = try #require(PathTools.realPath(temporary.path))   // the index stores resolved paths
        for (path, size) in [("Projects/app/big.bin", 400_000), ("Projects/app/note.txt", 100), ("Other/x.bin", 50_000)] {
            let url = URL(fileURLWithPath: root + "/" + path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: size).write(to: url)
        }
        let app = AppModel()
        await app.bootstrap()
        _ = try await StorageScanner(databaseURL: app.databaseURL, home: root)
            .scan(ScanConfiguration(roots: [ScanRoot(path: root, kind: .folder)], smallFileThreshold: 8192, progressInterval: 0)) { _ in }
        await app.scan.reload()
        await app.explorer.sessionDidChange()   // as after every scan in the app
        return (app, root)
    }

    private func folder(_ path: String, volume: Bool = false) -> DroppedItem {
        DroppedItem(url: URL(fileURLWithPath: path, isDirectory: true), path: path, isDirectory: true, isVolume: volume)
    }

    @Test func indexedFolderOpensInStorageExplorer() async throws {
        let (app, root) = try await scannedApp()
        defer { try? FileManager.default.removeItem(atPath: root) }
        // Dropped through a symlink (/var → /private/var): found all the same.
        let viaLink = FileManager.default.temporaryDirectory.path + "/" + (root as NSString).lastPathComponent + "/Projects/app"
        guard case .openFolder(let linked) = await app.route(for: folder(viaLink)) else { Issue.record("Symlinked path"); return }
        #expect(linked.path == root + "/Projects/app")
        guard case .openFolder(let record) = await app.route(for: folder(root + "/Projects/app")) else {
            Issue.record("An indexed folder opens in Storage Explorer"); return
        }
        #expect(record.path == root + "/Projects/app")

        await app.handleDroppedURLs([URL(fileURLWithPath: root + "/Projects/app", isDirectory: true)])
        #expect(app.pendingSection == .explorer)
        #expect(app.explorer.current?.path == root + "/Projects/app")
        #expect(app.scanOffer == nil)
    }

    @Test func filesOpenTheirFolder() async throws {
        let (app, root) = try await scannedApp()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let big = DroppedItem(url: URL(fileURLWithPath: root + "/Projects/app/big.bin"), path: root + "/Projects/app/big.bin", isDirectory: false, isVolume: false)
        guard case .revealFile(let record) = await app.route(for: big) else { Issue.record("An indexed file is revealed"); return }
        #expect(record.name == "big.bin")
        // A file below the index's threshold is only part of its folder's total: the folder opens.
        let note = DroppedItem(url: URL(fileURLWithPath: root + "/Projects/app/note.txt"), path: root + "/Projects/app/note.txt", isDirectory: false, isVolume: false)
        guard case .openFolder(let parent) = await app.route(for: note) else { Issue.record("A small file opens its folder"); return }
        #expect(parent.path == root + "/Projects/app")
        // A file outside the scan only explains itself.
        let outside = DroppedItem(url: URL(fileURLWithPath: "/nowhere/file.zip"), path: "/nowhere/file.zip", isDirectory: false, isVolume: false)
        guard case .notice = await app.route(for: outside) else { Issue.record("A file outside the scan gets a message"); return }
        // Folders win over files dropped with them.
        await app.handleDroppedURLs([URL(fileURLWithPath: root + "/Projects/app/big.bin"), URL(fileURLWithPath: root + "/Other", isDirectory: true)])
        #expect(app.explorer.current?.path == root + "/Other")
    }

    @Test func unknownFolderOffersToAddAndScan() async throws {
        let (app, root) = try await scannedApp()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let elsewhere = "/Volumes/Archive/Footage"
        let route = await app.route(for: folder(elsewhere))
        #expect(route == .offerScan(ScanOffer(item: folder(elsewhere), kind: .addFolder)))
        app.applyScanOffer(ScanOffer(item: folder(elsewhere), kind: .addFolder))
        app.applyScanOffer(ScanOffer(item: folder(elsewhere), kind: .addFolder))
        #expect(app.settings.extraScanFolders == [elsewhere])   // added once
        #expect(app.settings.scanRoots.contains { $0.path == elsewhere && $0.kind == .folder })
        #expect(app.explorerPathAfterScan == elsewhere)
        // Now inside the scan locations but still not scanned: just scan again.
        #expect(await app.route(for: folder(elsewhere + "/2026")) == .offerScan(ScanOffer(item: folder(elsewhere + "/2026"), kind: .rescan)))
        app.settings.extraScanFolders = []
    }

    @Test func disksGoToTheExternalVolumes() async throws {
        let (app, root) = try await scannedApp()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let disk = folder("/Volumes/Backup", volume: true)
        #expect(await app.route(for: disk) == .offerScan(ScanOffer(item: disk, kind: .addVolume)))
        app.applyScanOffer(ScanOffer(item: disk, kind: .addVolume))
        #expect(app.settings.externalVolumePaths == ["/Volumes/Backup"])
        #expect(app.settings.extraScanFolders.isEmpty)
        app.settings.externalVolumePaths = []

        let startup = folder("/", volume: true)
        app.settings.scanEntireDataVolume = false
        #expect(await app.route(for: startup) == .offerScan(ScanOffer(item: startup, kind: .entireDisk)))
        app.applyScanOffer(ScanOffer(item: startup, kind: .entireDisk))
        #expect(app.settings.scanEntireDataVolume)
        #expect(app.explorerPathAfterScan == PathTools.dataVolume)
        app.settings.scanEntireDataVolume = false
    }

    @Test func excludedFoldersAreExplained() async throws {
        let (app, root) = try await scannedApp()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let excluded = "/Volumes/Archive/Private"
        _ = try await app.store?.addExclusion(path: excluded, scope: .scan)
        guard case .notice = await app.route(for: folder(excluded + "/2025")) else { Issue.record("Excluded folders are not offered"); return }
    }

    @Test func droppedItemsKnowTheirKind() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PureCleanDropKind-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        #expect(DroppedItem(url: dir).isDirectory)
        #expect(!DroppedItem(url: dir).isVolume)
        #expect(!DroppedItem(url: file).isDirectory)
        let startup = DroppedItem(url: URL(fileURLWithPath: "/"))
        #expect(startup.isVolume && startup.isStartupDisk)
        #expect(startup.indexPath == PathTools.dataVolume)
    }
}
