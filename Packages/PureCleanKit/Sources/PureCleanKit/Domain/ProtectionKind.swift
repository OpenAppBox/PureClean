import Darwin
import Foundation

/// Why macOS refused to read or change an item.
public enum ProtectionKind: String, Sendable, Hashable, CaseIterable {
    /// Outside every folder the user allowed PureClean to use (App Sandbox).
    case sandbox
    /// macOS privacy protection: inside an allowed folder, yet refused. Full Disk Access opens it.
    case privacy
    /// macOS refused to move an app: Privacy & Security → App Management opens it.
    case appManagement
    /// Ordinary file permissions or ownership: needs an administrator, not a macOS setting.
    case permissions

    /// Classifies an `errno`. `insideGrant`: whether the item lies inside a folder the user allowed
    /// (always `true` outside the App Sandbox). `nil` when the error isn't a refusal.
    ///
    /// Inside the App Sandbox both the sandbox and macOS privacy protection answer `EPERM`; only the
    /// folder grants tell them apart. `EACCES` comes from file permissions.
    public static func classify(errno code: Int32, insideGrant: Bool) -> ProtectionKind? {
        switch code {
        case EPERM: insideGrant ? .privacy : .sandbox
        case EACCES: .permissions
        default: nil
        }
    }

    /// Classifies an error from Foundation or a system call (also a Cocoa error wrapping a POSIX one).
    public static func classify(_ error: Error, insideGrant: Bool) -> ProtectionKind? {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return classify(errno: Int32(ns.code), insideGrant: insideGrant) }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain,
           let kind = classify(errno: Int32(underlying.code), insideGrant: insideGrant) {
            return kind
        }
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoPermissionError || ns.code == NSFileWriteNoPermissionError {
            return .permissions
        }
        return nil
    }
}
