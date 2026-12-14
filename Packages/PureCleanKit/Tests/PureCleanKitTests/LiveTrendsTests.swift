import Foundation
import Testing
@testable import PureCleanKit

/// Read-only checks of 1.1's features against the real Mac. Opt-in:
/// `PURECLEAN_LIVE=1 swift test --filter LiveTrends`. Scans write only to temporary databases;
/// nothing is moved or deleted. Prints what it found for review.
@Suite("Live trends and developer locations (read-only, opt-in)", .serialized)
struct LiveTrendsTests {
    var enabled: Bool { ProcessInfo.processInfo.environment["PURECLEAN_LIVE"] == "1" }
    let home = FileManager.default.homeDirectoryForCurrentUser.path

    private func temporaryDatabase(_ name: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(name)-\(UUID().uuidString).sqlite")
    }

    private func remove(_ db: URL) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: db.path + suffix) }
    }

    private func describe(_ report: GrowthReport?) -> String {
        guard let report else { return "no report" }
        let changes = report.changes.prefix(12).map { change in
            "\(change.path.replacingOccurrences(of: home, with: "~")) \(change.delta >= 0 ? "+" : "")\(change.delta / 1_000_000) MB [\(change.kind)]"
        }
        return "baseline=\(report.baseline.id) latest=\(report.latest.id) limited=\(report.limitedDetail) changes=\(report.changes.count) \(changes)"
    }

    /// Home scan, entire-disk scan, home scan again: each comparison looks only where both scans
    /// looked, so the home/disk difference itself must not show up as growth.
    @Test func realScansCompareOnlyWhereBothLooked() async throws {
        guard enabled else { return }
        let db = temporaryDatabase("PureCleanLiveTrends")
        defer { remove(db) }
        let scanner = StorageScanner(databaseURL: db)
        let first = try await scanner.scan(ScanConfiguration(roots: [.home()])) { _ in }
        let disk = try await scanner.scan(ScanConfiguration(roots: [ScanRoot(path: PathTools.dataVolume, kind: .dataVolume)])) { _ in }
        let store = try LocalStore(url: db)
        let homeToDisk = try await store.growthReport(period: .sinceLastScan)
        print("LIVE growth home→disk: \(describe(homeToDisk))")
        let second = try await scanner.scan(ScanConfiguration(roots: [.home()])) { _ in }
        let diskToHome = try await store.growthReport(period: .sinceLastScan)
        print("LIVE growth disk→home: \(describe(diskToHome))")
        print("LIVE sessions: home \(first.id) \(first.allocatedSize / 1_000_000) MB, disk \(disk.id) \(disk.allocatedSize / 1_000_000) MB, home \(second.id) \(second.allocatedSize / 1_000_000) MB")

        #expect(homeToDisk?.baseline.id == first.id)
        #expect(diskToHome?.baseline.id == disk.id)      // the disk scan covers the home folder
        // Nothing outside the home folder can appear in a comparison with a home-folder scan.
        for report in [homeToDisk, diskToHome].compactMap({ $0 }) {
            #expect(report.changes.allSatisfy { PathTools.isSameOrInside($0.path, home) })
        }
    }

    /// The project folders the Developer page would list for a real folder of projects
    /// (`PURECLEAN_LIVE_PROJECTS`, default: the home folder), and the developer locations in the home folder.
    @Test func realProjectFoldersAndLocations() async throws {
        guard enabled else { return }
        let projects = ProcessInfo.processInfo.environment["PURECLEAN_LIVE_PROJECTS"] ?? home
        let db = temporaryDatabase("PureCleanLiveProjects")
        defer { remove(db) }
        let started = Date()
        let session = try await StorageScanner(databaseURL: db).scan(ScanConfiguration(roots: [ScanRoot(path: projects, kind: .folder)])) { _ in }
        let store = try LocalStore(url: db)
        let records = try await store.directories(sessionID: session.id, named: ProjectFolderKind.allNames)
        let items = await DeveloperStorageInspector().inspect()
        let found = ProjectFolderFinder.classify(records, excludedRoots: items.compactMap(\.path))
        print("LIVE projects: scanned \(projects) in \(Int(Date().timeIntervalSince(started)))s; \(records.count) folders with a project folder's name")
        for kind in ProjectFolderKind.allCases {
            let named = records.filter { kind.names.contains($0.name) }
            let kept = found[kind] ?? []
            let total = kept.reduce(Int64(0)) { $0 + $1.allocatedSize }
            let sample = kept.prefix(4).map { "\($0.path.replacingOccurrences(of: projects, with: "…")) \($0.allocatedSize / 1_000_000) MB" }
            print("LIVE projects \(kind.rawValue): \(named.count) named, \(kept.count) kept, \(total / 1_000_000) MB \(sample)")
            // A kept folder is never inside another kept folder or inside node_modules.
            #expect(kept.allSatisfy { !$0.path.contains("/node_modules/") || kind == .nodeModules && !(($0.path as NSString).deletingLastPathComponent).contains("/node_modules") })
        }
        let all = found.values.flatMap { $0 }.map(\.path)
        #expect(all.allSatisfy { path in !all.contains { PathTools.isStrictlyInside(path, $0) } })
        print("LIVE developer locations: \(items.map { "\($0.id)=\(($0.size?.allocatedSize ?? 0) / 1_000_000)MB/\($0.children.count)" })")
    }
}
