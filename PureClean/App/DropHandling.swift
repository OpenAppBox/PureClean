import AppKit
import Foundation
import PureCleanKit

/// A folder, disk or file dropped on the window or the Dock icon, or opened with "Open With".
struct DroppedItem: Equatable {
    /// The URL as it arrived: it carries the sandbox's permission to read the item, which
    /// `FolderAccess.remember` turns into a lasting grant.
    var url: URL
    var path: String
    var isDirectory: Bool
    var isVolume: Bool

    init(url: URL) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isVolumeKey])
        self.init(url: url, path: url.standardizedFileURL.path, isDirectory: values?.isDirectory ?? url.hasDirectoryPath,
                  isVolume: values?.isVolume ?? false)
    }

    init(url: URL, path: String, isDirectory: Bool, isVolume: Bool) {
        self.url = url
        self.path = path
        self.isDirectory = isDirectory
        self.isVolume = isVolume
    }

    var name: String {
        FileManager.default.displayName(atPath: path)
    }

    /// The startup disk ("Macintosh HD"): its whole-disk scan is recorded at the Data volume.
    var isStartupDisk: Bool { path == "/" || path == PathTools.dataVolume }

    /// The path the scan index uses for this item: symlinks resolved (a drop can come through one,
    /// such as /var → /private/var), Data-volume paths in their visible form.
    var indexPath: String {
        isStartupDisk ? PathTools.dataVolume : PathTools.canonicalizingDataVolume(PathTools.realPath(path) ?? path)
    }
}

/// An offer to scan a dropped folder or disk that the last scan doesn't show.
struct ScanOffer: Identifiable, Equatable {
    enum Kind: Equatable {
        /// A folder outside the scan locations: added to "Also scan these folders".
        case addFolder
        /// A disk: added to the external volumes to scan.
        case addVolume
        /// The startup disk: switches to scanning the entire disk.
        case entireDisk
        /// Already inside a scan location, just not in the last scan (new, or never scanned yet).
        case rescan
    }

    var item: DroppedItem
    var kind: Kind
    var id: String { item.path }
}

/// Where a drop leads.
enum DropRoute: Equatable {
    /// Storage Explorer opens at this folder.
    case openFolder(FileRecord)
    /// Storage Explorer opens the folder that holds this file and selects it.
    case revealFile(FileRecord)
    case offerScan(ScanOffer)
    /// Nothing to show; the reason is said in a short message.
    case notice(String)
}

extension AppModel {
    /// Handles items dropped on the window or the Dock icon: the first one PureClean can show.
    func handleDroppedURLs(_ urls: [URL]) async {
        let items = urls.filter(\.isFileURL).map(DroppedItem.init(url:))
        // Folders and disks first: a file is only shown when nothing better was dropped.
        guard let item = items.first(where: \.isDirectory) ?? items.first else { return }
        switch await route(for: item) {
        case .openFolder(let record):
            pendingSection = .explorer
            await explorer.open(record)
        case .revealFile(let record):
            pendingSection = .explorer
            await explorer.reveal(record)
        case .offerScan(let offer):
            scanOffer = offer
        case .notice(let message):
            dropNotice = message
        }
    }

    /// Decides what a drop shows, from the latest scan index and the scan settings. Changes nothing.
    func route(for item: DroppedItem) async -> DropRoute {
        if let store, let session = try? await store.latestBrowsableSession() {
            if let record = try? await store.entry(sessionID: session.id, path: item.indexPath), !record.flags.isHidden {
                return record.isContainer ? .openFolder(record) : .revealFile(record)
            }
            // Files smaller than the index's threshold are only counted in their folder's total.
            if !item.isDirectory {
                let parent = (item.indexPath as NSString).deletingLastPathComponent
                if let folder = try? await store.entry(sessionID: session.id, path: parent), !folder.flags.isHidden, folder.isContainer {
                    return .openFolder(folder)
                }
            }
        }
        guard item.isDirectory else {
            return .notice(String(localized: "“\(item.name)” isn’t in your last scan. Drop a folder or disk to scan it."))
        }
        let excluded = (try? await store?.exclusions(scope: .scan).map(\.path)) ?? []
        if excluded.contains(where: { PathTools.isSameOrInside(PathTools.dataVolumeForm(item.indexPath), PathTools.dataVolumeForm($0)) }) {
            return .notice(String(localized: "“\(item.name)” is excluded from scans. You can change this in Settings → Exclusions."))
        }
        if scan.isBusy {
            return .notice(String(localized: "A scan is running. Drop “\(item.name)” again when it has finished."))
        }
        let covered = settings.scanRoots.contains {
            PathTools.isSameOrInside(PathTools.dataVolumeForm(item.indexPath), PathTools.dataVolumeForm($0.path))
        }
        let kind: ScanOffer.Kind
        if covered {
            kind = .rescan
        } else if item.isStartupDisk {
            kind = .entireDisk
        } else if item.isVolume {
            kind = .addVolume
        } else {
            kind = .addFolder
        }
        return .offerScan(ScanOffer(item: item, kind: kind))
    }

    /// Adds the offered folder or disk to the scan locations (Settings → Scanning) and keeps
    /// access to it. Starting the scan is the caller's step.
    func applyScanOffer(_ offer: ScanOffer) {
        let path = offer.item.path
        // The drop's permission becomes a lasting grant, unless a granted folder already contains it.
        if !access.hasAccess(to: path) { access.remember(offer.item.url) }
        switch offer.kind {
        case .addFolder:
            if !settings.extraScanFolders.contains(path) { settings.extraScanFolders.append(path) }
        case .addVolume:
            if !settings.externalVolumePaths.contains(path) { settings.externalVolumePaths.append(path) }
        case .entireDisk:
            settings.scanEntireDataVolume = true
        case .rescan:
            break
        }
        explorerPathAfterScan = offer.item.indexPath
    }

    /// "Add and Scan" / "Scan Now": the scan shows its progress on the Overview; when it finishes,
    /// Storage Explorer opens at the dropped folder.
    func acceptScanOffer(_ offer: ScanOffer) {
        scanOffer = nil
        applyScanOffer(offer)
        pendingSection = .overview
        scan.start()
        if !scan.isBusy { explorerPathAfterScan = nil }   // access refused: nothing will open later
    }

    /// After a completed scan, opens the folder that was dropped to start it.
    func openDroppedFolderAfterScan() async {
        guard let path = explorerPathAfterScan else { return }
        explorerPathAfterScan = nil
        guard let store, let session = try? await store.latestBrowsableSession(),
              let record = try? await store.entry(sessionID: session.id, path: path), record.isContainer else { return }
        pendingSection = .explorer
        await explorer.open(record)
    }
}

private extension EntryFlags {
    /// Moved to the Trash since the scan.
    var isHidden: Bool { rawValue & EntryFlags.hiddenMask != 0 }
}
