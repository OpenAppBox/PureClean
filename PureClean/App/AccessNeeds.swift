import Foundation
import PureCleanKit

/// Access an action is missing. Instead of an Open panel in the middle of a task, the window shows
/// one sheet that says what is needed and why; after the user allows it, the action continues.
struct AccessNeed: Identifiable {
    enum Kind: Equatable {
        /// Anything on the startup disk: one grant for the whole disk, asked once.
        case disk
        /// A folder on another disk.
        case folder(String)
    }

    let id = UUID()
    let kind: Kind
    /// What the user was doing, e.g. "Needed to scan the entire disk."
    let purpose: String
    /// Runs once access is there.
    let then: @MainActor () -> Void

    /// What to ask for so that `path` becomes readable: the whole startup disk for anything on it,
    /// the folder itself on another disk.
    static func kind(for path: String) -> Kind {
        FolderAccess.isOnOtherDisk(path) ? .folder(path) : .disk
    }
}

extension AppModel {
    /// Whether every path in `paths` is accessible. If not, shows the access sheet for the first
    /// missing one (which runs `then` once it's allowed) and returns `false`.
    func ensureAccess(to paths: [String], purpose: String, then: @escaping @MainActor () -> Void) -> Bool {
        guard let missing = paths.first(where: { !access.hasAccess(to: $0) }) else { return true }
        accessNeed = AccessNeed(kind: AccessNeed.kind(for: missing), purpose: purpose, then: then)
        return false
    }

    /// The access sheet's Allow Access button: one Open panel; continues the action if allowed.
    func grant(_ need: AccessNeed) {
        accessNeed = nil
        let allowed: Bool
        switch need.kind {
        case .disk:
            allowed = access.requestDisk()
        case .folder(let path):
            let name = FileManager.default.displayName(atPath: path)
            allowed = access.request(path, message: String(localized: "Choose “\(name)” so PureClean can measure it. Only names, sizes and dates are read."))
        }
        guard allowed else { return }
        privacy.refresh()
        need.then()
    }
}
