import AppKit
import Foundation
import Observation
import PureCleanKit

/// Whether PureClean has Full Disk Access, kept current: checked at launch and again whenever
/// PureClean becomes active (at most every 5 seconds), so returning from System Settings updates
/// every note at once.
@Observable
final class PrivacyAccess {
    private(set) var fullDiskAccess: FullDiskAccess.Status = .unknown

    @ObservationIgnored private var homeGranted: () -> Bool = { false }
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private var observer: NSObjectProtocol?
    /// How many times the status was checked (tests).
    @ObservationIgnored private(set) var checkCount = 0
    static let minimumInterval: TimeInterval = 5

    /// Starts watching. `homeGranted`: whether the home folder is granted (App Sandbox); without it
    /// the status can't be known.
    func start(homeGranted: @escaping () -> Bool) {
        self.homeGranted = homeGranted
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfDue() }
        }
    }

    func refreshIfDue(now: Date = Date()) {
        if let lastCheck, now.timeIntervalSince(lastCheck) < Self.minimumInterval { return }
        refresh(now: now)
    }

    func refresh(now: Date = Date()) {
        lastCheck = now
        checkCount += 1
        let granted = homeGranted()
        Task {
            fullDiskAccess = await Task.detached { FullDiskAccess.status(homeGranted: granted) }.value
        }
    }

    /// Whether Full Disk Access would lift a refusal of this kind (and isn't allowed yet).
    func wouldHelp(_ kind: ProtectionKind?) -> Bool {
        kind == .privacy && fullDiskAccess != .granted
    }
}

/// Whether PureClean has Full Disk Access, judged by reading a folder only that permission opens
/// (no prompt is shown; macOS just refuses). Unknown when none exists or, in the App Sandbox, when
/// the home folder hasn't been granted yet.
enum FullDiskAccess {
    enum Status { case granted, denied, unknown }

    /// - Parameter homeGranted: in the App Sandbox, whether the home folder is granted; without it
    ///   the sandbox, not Full Disk Access, refuses the read.
    nonisolated static func status(homeGranted: Bool = !PathTools.isSandboxed) -> Status {
        guard homeGranted else { return .unknown }
        let library = PathTools.userHome + "/Library/"
        for folder in ["Safari", "Mail", "Messages", "Containers/com.apple.Safari"] {
            let path = library + folder
            guard case .success = FileStat.lstat(path) else { continue }
            return (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil ? .granted : .denied
        }
        return .unknown
    }
}

extension AppModel {
    /// Which protection left an app's associated item partly unread, if one did.
    func protection(of association: AppAssociation) -> ProtectionKind? {
        association.deniedErrno.flatMap { ProtectionKind.classify(errno: $0, insideGrant: access.hasAccess(to: association.path)) }
    }

    /// How many of `associations` macOS privacy protection kept PureClean from reading fully.
    func privacyProtectedCount(_ associations: [AppAssociation]) -> Int {
        associations.filter { protection(of: $0) == .privacy }.count
    }
}
