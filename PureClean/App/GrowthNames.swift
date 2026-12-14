import AppKit
import PureCleanKit

/// Readable names for the folders "What grew" lists: the names PureClean already uses for developer
/// locations, the app a container or support folder belongs to, otherwise the folder's own name.
enum GrowthNames {
    private static let developerTitles = DeveloperStorageInspector().locationTitles
    private static let library = PathTools.userHome + "/Library"
    /// Folders whose children are named after the bundle identifier of the app they belong to.
    private static let perAppFolders: Set<String> = [
        library + "/Containers", library + "/Application Support", library + "/Caches",
        library + "/HTTPStorages", library + "/Logs", library + "/WebKit",
    ]
    private static var appNames: [String: String] = [:]
    private static var unknownIDs: Set<String> = []

    static func title(for path: String) -> String {
        if let title = developerTitles[path] { return title }
        if path == PathTools.dataVolume || path == "/" { return startupDiskName }
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        if perAppFolders.contains(parent), let app = appName(bundleID: name) { return app }
        if parent == library + "/Group Containers", let app = appName(groupContainer: name) { return app }
        return name
    }

    /// Where the folder is (`~/Library/Containers`), shown next to its name.
    static func location(for path: String) -> String? {
        let parent = (path as NSString).deletingLastPathComponent
        return parent == "/" || parent.isEmpty ? nil : abbreviate(parent)
    }

    private static func appName(bundleID: String) -> String? {
        guard PathTools.looksLikeBundleIdentifier(bundleID) else { return nil }
        let key = bundleID.lowercased()
        if let cached = appNames[key] { return cached }
        if unknownIDs.contains(key) { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            unknownIDs.insert(key)
            return nil
        }
        let name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
        appNames[key] = name
        return name
    }

    /// `ABCDE12345.com.example.app` or `group.com.example.app` → the app `com.example.app`.
    private static func appName(groupContainer name: String) -> String? {
        var parts = name.split(separator: ".").map(String.init)
        if let first = parts.first, first == "group" || (first.count == 10 && first.allSatisfy { $0.isUppercase || $0.isNumber }) {
            parts.removeFirst()
        }
        return appName(bundleID: parts.joined(separator: "."))
    }
}
