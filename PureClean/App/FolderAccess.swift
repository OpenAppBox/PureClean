import AppKit
import Foundation
import Observation
import PureCleanKit

/// Folder access inside the App Sandbox.
///
/// Inside the App Sandbox PureClean can only read and move items in folders the user picked in an
/// Open panel. Each grant is remembered as a security-scoped bookmark and reactivated at launch.
/// One grant for the startup disk (`/`) covers the home folder, /Applications (uninstalling) and
/// entire-disk scans; users who prefer can grant only their home folder.
/// A grant for a folder on a disk that isn't connected (an external drive under /Volumes) is kept
/// and reactivated as soon as that disk is mounted again.
/// Outside the sandbox (unsigned test builds) every check passes and nothing is stored.
@Observable
final class FolderAccess {
    /// `false` outside the sandbox: normal user permissions apply.
    let isRequired: Bool
    /// Paths with an active grant.
    private(set) var granted: [String] = []
    /// Paths with a kept grant whose disk isn't connected right now.
    private(set) var offline: [String] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let system: BookmarkSystem
    @ObservationIgnored private var active: [String: URL] = [:]
    @ObservationIgnored private var mountObserver: NSObjectProtocol?
    private static let key = "folderAccessBookmarks"

    init(defaults: UserDefaults = .standard, isRequired: Bool = PathTools.isSandboxed, system: BookmarkSystem = .live) {
        self.defaults = defaults
        self.isRequired = isRequired
        self.system = system
        guard isRequired else { return }
        restore()
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnectOffline() }
        }
    }

    var home: String { PathTools.userHome }

    /// The startup disk: one grant for everything on it.
    nonisolated static let diskPath = "/"

    /// Whether `path` lies inside a granted folder (always `true` outside the sandbox).
    /// A grant for the startup disk doesn't reach other disks mounted under /Volumes: each of
    /// those needs its own grant (from a drop or a folder pick).
    func hasAccess(to path: String) -> Bool {
        !isRequired || granted.contains { Self.grant($0, covers: path) }
    }

    nonisolated static func grant(_ grant: String, covers path: String) -> Bool {
        guard PathTools.isSameOrInside(path, grant) else { return false }
        return grant != diskPath || !isOnOtherDisk(path)
    }

    /// Whether `path` is on a disk mounted under /Volumes (not the startup disk).
    nonisolated static func isOnOtherDisk(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: true).first == "Volumes"
            && path.split(separator: "/", omittingEmptySubsequences: true).count >= 2
    }

    var hasHomeAccess: Bool { hasAccess(to: home) }

    /// How much of the startup disk PureClean may look at.
    enum Coverage: Equatable {
        case none
        /// Only the home folder (and any folders added one by one).
        case homeOnly
        /// The whole startup disk.
        case disk
    }

    var coverage: Coverage {
        if !isRequired || granted.contains(Self.diskPath) { return .disk }
        return hasHomeAccess ? .homeOnly : .none
    }

    /// Grants other than the startup disk and the home folder: folders and drives added one by one.
    var otherGrants: [String] {
        granted.filter { $0 != Self.diskPath && $0 != home }
    }

    /// Asks for the whole startup disk with one Open panel, already at the disk.
    @discardableResult
    func requestDisk() -> Bool {
        request(Self.diskPath, message: String(localized: "“\(startupDiskName)” is already open. Click Allow Access. PureClean reads only names, sizes and dates."))
    }

    /// Asks for the home folder only (the narrower choice).
    @discardableResult
    func requestHome() -> Bool {
        let name = FileManager.default.displayName(atPath: home)
        return request(home, message: String(localized: "Choose your home folder (“\(name)”) so PureClean can measure it."))
    }

    /// Asks for access to `path` with an Open panel opened at that folder, unless it is already
    /// granted. Returns whether access is available afterwards. User-initiated actions only.
    @discardableResult
    func request(_ path: String, message: String) -> Bool {
        guard isRequired, !hasAccess(to: path) else { return true }
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = String(localized: "Allow Access")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        remember(url)
        return hasAccess(to: path)
    }

    /// Stores a grant for a folder the user picked in any Open panel (scan folders, duplicates…).
    func remember(_ url: URL) {
        guard isRequired else { return }
        let path = url.standardizedFileURL.path
        guard let data = system.makeBookmark(url) else { return }
        var stored = storedBookmarks
        stored[path] = data
        defaults.set(stored, forKey: Self.key)
        offline.removeAll { $0 == path }
        activate(url, as: path)
    }

    func revoke(_ path: String) {
        if let url = active[path] { system.stopAccess(url) }
        active[path] = nil
        var stored = storedBookmarks
        stored[path] = nil
        defaults.set(stored, forKey: Self.key)
        granted.removeAll { $0 == path }
        offline.removeAll { $0 == path }
    }

    /// Tries the grants whose disk wasn't connected again. Runs whenever a disk is mounted.
    func reconnectOffline() {
        guard !offline.isEmpty else { return }
        var stored = storedBookmarks
        let mounted = system.mountedVolumes()
        for path in offline {
            guard let data = stored[path] else { offline.removeAll { $0 == path }; continue }
            switch open(data, as: path, mounted: mounted) {
            case .opened(let refreshed):
                offline.removeAll { $0 == path }
                if let refreshed { stored[path] = refreshed }
            case .unusable:
                offline.removeAll { $0 == path }
                stored[path] = nil
            case .notConnected, .missing:
                // Still not there, or another disk with the same name: keep the grant until
                // its own disk comes back or the user revokes it.
                break
            }
        }
        defaults.set(stored, forKey: Self.key)
    }

    /// Whether `path` is on a disk under /Volumes that isn't mounted right now.
    nonisolated static func isOnDisconnectedVolume(_ path: String, mounted: Set<String>) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "Volumes" else { return false }
        return !mounted.contains("/Volumes/\(parts[1])")
    }

    // MARK: Private

    private var storedBookmarks: [String: Data] {
        defaults.dictionary(forKey: Self.key) as? [String: Data] ?? [:]
    }

    private enum Outcome {
        case opened(refreshed: Data?)
        /// The disk it lives on isn't connected: keep the grant.
        case notConnected
        /// The folder is gone (its disk is connected, or it isn't on an external disk).
        case missing
        /// The bookmark itself can't be read.
        case unusable
    }

    private func restore() {
        var stored = storedBookmarks
        let mounted = system.mountedVolumes()
        for (path, data) in stored {
            switch open(data, as: path, mounted: mounted) {
            case .opened(let refreshed):
                if let refreshed { stored[path] = refreshed }
            case .notConnected:
                offline.append(path)
            case .missing, .unusable:
                stored[path] = nil   // the folder is gone or the grant was revoked
            }
        }
        offline.sort()
        defaults.set(stored, forKey: Self.key)
    }

    private func open(_ data: Data, as path: String, mounted: Set<String>) -> Outcome {
        do {
            let (url, isStale) = try system.resolve(data)
            activate(url, as: path)
            return .opened(refreshed: isStale ? system.makeBookmark(url) : nil)
        } catch {
            let error = error as NSError
            if error.domain == NSCocoaErrorDomain, error.code == NSFileReadCorruptFileError { return .unusable }
            return Self.isOnDisconnectedVolume(path, mounted: mounted) ? .notConnected : .missing
        }
    }

    private func activate(_ url: URL, as path: String) {
        guard active[path] == nil, system.startAccess(url) else { return }
        active[path] = url
        if !granted.contains(path) { granted.append(path) }
        granted.sort()
    }
}

/// The calls `FolderAccess` makes to the system for its bookmarks; tests replace them.
struct BookmarkSystem {
    var resolve: (Data) throws -> (url: URL, isStale: Bool)
    var makeBookmark: (URL) -> Data?
    var startAccess: (URL) -> Bool
    var stopAccess: (URL) -> Void
    /// Paths of the volumes mounted right now.
    var mountedVolumes: () -> Set<String>

    static let live = BookmarkSystem(
        resolve: { data in
            var stale = false
            // No UI and no mounting: a network share isn't reconnected (or a password asked for)
            // just because PureClean launched; its grant waits until the share is mounted.
            let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
            return (url, stale)
        },
        makeBookmark: { url in
            try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        },
        startAccess: { $0.startAccessingSecurityScopedResource() },
        stopAccess: { $0.stopAccessingSecurityScopedResource() },
        mountedVolumes: {
            let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
            return Set(urls.map { $0.standardizedFileURL.path })
        }
    )
}
