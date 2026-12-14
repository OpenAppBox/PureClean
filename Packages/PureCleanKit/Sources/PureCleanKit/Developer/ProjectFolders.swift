import Foundation

/// Folders a project tool creates inside a project and can create again: installed dependencies,
/// build output, virtual environments. Found by name in the scan index, then confirmed by the file
/// the tool keeps next to (or inside) them.
public enum ProjectFolderKind: String, CaseIterable, Sendable, Hashable {
    case nodeModules
    case rustTarget
    case pythonVenv
    case cocoaPods
    case swiftPMBuild

    /// The folder names this kind uses.
    public var names: [String] {
        switch self {
        case .nodeModules: ["node_modules"]
        case .rustTarget: ["target"]
        case .pythonVenv: [".venv", "venv"]
        case .cocoaPods: ["Pods"]
        case .swiftPMBuild: [".build"]
        }
    }

    /// The file that proves the folder belongs to the tool, relative to the folder's parent
    /// (`Cargo.toml` next to `target`) or, for virtual environments, to the folder itself.
    var marker: (file: String, inside: Bool)? {
        switch self {
        case .nodeModules: nil
        case .rustTarget: ("Cargo.toml", false)
        case .pythonVenv: ("pyvenv.cfg", true)
        case .cocoaPods: ("Podfile", false)
        case .swiftPMBuild: ("Package.swift", false)
        }
    }

    /// Every name of every kind, for one index query.
    public static var allNames: [String] { allCases.flatMap(\.names) }

    static func kind(named name: String) -> ProjectFolderKind? {
        allCases.first { $0.names.contains(name) }
    }
}

public enum ProjectFolderFinder {
    /// Sorts index records into project folders.
    ///
    /// - A record must be a folder with an exact name of a kind, and its marker must exist
    ///   (`fileExists` is called with the marker's full path).
    /// - Folders inside another found project folder (a package's own `node_modules`, a dependency's
    ///   `.build` inside `.build/checkouts`) and folders inside `node_modules` are left out: removing the
    ///   outer folder already covers them.
    /// - Folders inside `excludedRoots` (locations the Developer page lists on its own, such as
    ///   DerivedData or the Cargo registry) are left out, so nothing is counted twice.
    public static func classify(_ records: [FileRecord], excludedRoots: [String] = [],
                                fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) })
        -> [ProjectFolderKind: [FileRecord]] {
        var found: [(kind: ProjectFolderKind, record: FileRecord)] = []
        for record in records where record.isContainer {
            guard let kind = ProjectFolderKind.kind(named: record.name) else { continue }
            let parent = (record.path as NSString).deletingLastPathComponent
            if parent.split(separator: "/").contains("node_modules") { continue }
            if excludedRoots.contains(where: { PathTools.isSameOrInside(record.path, $0) }) { continue }
            if let marker = kind.marker {
                let base = marker.inside ? record.path : parent
                guard fileExists(base + "/" + marker.file) else { continue }
            }
            found.append((kind, record))
        }
        let paths = found.map(\.record.path)
        var result: [ProjectFolderKind: [FileRecord]] = [:]
        for entry in found where !paths.contains(where: { PathTools.isStrictlyInside(entry.record.path, $0) }) {
            result[entry.kind, default: []].append(entry.record)
        }
        return result
    }
}
