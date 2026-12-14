import Foundation
import Testing
@testable import PureCleanKit

/// "What grew": the folders that explain a change, compared only where both scans measured them.
private let gb: Int64 = 1_000_000_000

@Suite("What grew")
struct GrowthTests {
    static let home = "/Users/alex"
    static let homeRoot = [ScanRoot(path: home, kind: .home)]
    static let diskRoot = [ScanRoot(path: PathTools.dataVolume, kind: .dataVolume)]

    static func session(_ id: Int64, daysAgo: Double = 0, roots: [ScanRoot] = homeRoot, excluded: [String] = [],
                        detailed: Bool = true, now: Date = Date()) -> TrendSession {
        TrendSession(id: id, startedAt: now.addingTimeInterval(-daysAgo * 86_400), roots: roots, excludedPaths: excluded,
                     detailMinimum: detailed ? GrowthAnalyzer.detailMinimum : nil)
    }

    /// Rows keyed by path relative to the home folder ("" is the home folder itself).
    static func rows(_ sizes: [String: Int64]) -> [String: Int64] {
        Dictionary(uniqueKeysWithValues: sizes.map { ($0.key.isEmpty ? home : home + "/" + $0.key, $0.value) })
    }

    static func explain(_ before: [String: Int64], _ after: [String: Int64],
                        baseline: TrendSession = session(1), latest: TrendSession = session(2)) -> [GrowthChange] {
        GrowthAnalyzer.explain(latest: latest, latestRows: rows(after), baseline: baseline, baselineRows: rows(before))
    }

    // MARK: Explanation

    @Test func passThroughFoldersGiveWayToTheFolderThatGrew() {
        let before = ["": 50 * gb, "Library": 20 * gb, "Library/Developer": 6 * gb, "Library/Developer/Xcode": 5 * gb,
                      "Library/Developer/Xcode/DerivedData": 4 * gb, "Downloads": 2 * gb]
        let after = ["": 63 * gb, "Library": 30 * gb, "Library/Developer": 15 * gb, "Library/Developer/Xcode": 14 * gb,
                     "Library/Developer/Xcode/DerivedData": 12_500_000_000, "Downloads": 5 * gb]
        let changes = Self.explain(before, after)
        // Library (+10) is explained by Developer (+9), Developer by Xcode, Xcode by DerivedData (+8.5).
        #expect(changes.map(\.path) == [Self.home + "/Library/Developer/Xcode/DerivedData", Self.home + "/Downloads"])
        #expect(changes.first?.delta == 8_500_000_000)
        #expect(changes.first?.kind == .grew)
    }

    @Test func aFolderStaysWhenItsListedFoldersExplainTooLittle() {
        // Library grew 10 GB; only 3 GB of it is in a recorded folder (the rest in many small ones).
        let before = ["": 50 * gb, "Library": 20 * gb, "Library/Caches": 1 * gb]
        let after = ["": 60 * gb, "Library": 30 * gb, "Library/Caches": 4 * gb]
        #expect(Self.explain(before, after).map(\.path) == [Self.home + "/Library", Self.home + "/Library/Caches"])
    }

    @Test func growthAndShrinkingAreSeparated() {
        // Library +1 GB is the sum of Containers +3 GB and Caches −2 GB: the two real changes are listed.
        let before = ["": 50 * gb, "Library": 20 * gb, "Library/Containers": 5 * gb, "Library/Caches": 4 * gb]
        let after = ["": 51 * gb, "Library": 21 * gb, "Library/Containers": 8 * gb, "Library/Caches": 2 * gb]
        let changes = Self.explain(before, after)
        #expect(changes.map(\.path) == [Self.home + "/Library/Containers", Self.home + "/Library/Caches"])
        #expect(changes.map(\.kind) == [.grew, .shrank])
        #expect(changes.last?.delta == -2 * gb)
    }

    @Test func foldersUnderTheDetailSizeAppearAndFallBelow() {
        // Docker wasn't recorded before (under 100 MB); Old Project isn't now.
        let before = ["": 50 * gb, "Library": 20 * gb, "Library/Old Project": 3 * gb]
        let after = ["": 54 * gb, "Library": 24 * gb, "Library/Docker": 7 * gb]
        let changes = Self.explain(before, after)
        #expect(changes.map(\.path) == [Self.home + "/Library/Docker", Self.home + "/Library/Old Project"])
        #expect(changes[0].kind == .appeared && changes[0].before == nil && changes[0].delta == 7 * gb)
        #expect(changes[1].kind == .fellBelow && changes[1].after == nil && changes[1].delta == -3 * gb)
    }

    @Test func aNewTopLevelFolderGrewFromNothing() {
        let changes = Self.explain(["": 50 * gb], ["": 52 * gb, "Projects": 2 * gb])
        #expect(changes.count == 1)
        #expect(changes.first?.before == 0 && changes.first?.kind == .grew)
    }

    @Test func theSmallestListedChangeIsTheMinimum() {
        let minimum = GrowthAnalyzer.minimumChange
        let before = ["": 50 * gb, "A": 10 * gb, "B": 10 * gb]
        let after = ["": 50 * gb + 2 * minimum, "A": 10 * gb + minimum, "B": 10 * gb + minimum - 1]
        #expect(Self.explain(before, after).map(\.path) == [Self.home + "/A"])
    }

    @Test func anOlderScanWithoutDetailComparesTopLevelFoldersOnly() {
        // The baseline (from PureClean 1.0) recorded only the top level: deeper folders are unknown there.
        let before = ["": 50 * gb, "Library": 20 * gb]
        let after = ["": 60 * gb, "Library": 30 * gb, "Library/Developer": 9 * gb]
        let changes = Self.explain(before, after, baseline: Self.session(1, detailed: false))
        #expect(changes.map(\.path) == [Self.home + "/Library"])
    }

    @Test func nothingToCompareWithAnEmptyBaseline() {
        #expect(Self.explain([:], ["": 60 * gb, "Library": 30 * gb]).isEmpty)
    }

    @Test func aFolderExcludedInOnlyOneScanIsNotCompared() {
        // Movies was excluded in the latest scan: Movies and the home folder "shrank" by the exclusion.
        let before = ["": 80 * gb, "Movies": 30 * gb, "Documents": 5 * gb]
        let after = ["": 50 * gb, "Movies": 0, "Documents": 9 * gb]
        let changes = Self.explain(before, after, latest: Self.session(2, excluded: [Self.home + "/Movies"]))
        #expect(changes.map(\.path) == [Self.home + "/Documents"])
    }

    @Test func aHomeScanAndAWholeDiskScanAreComparedWhereBothMeasured() {
        // Paths are stored as Finder shows them in both kinds of scan.
        let baseline = Self.session(1, roots: Self.homeRoot)
        let latest = Self.session(2, roots: Self.diskRoot)
        let before = [Self.home: 50 * gb, Self.home + "/Library": 20 * gb]
        let after = [PathTools.dataVolume: 300 * gb, "/Applications": 40 * gb, "/Users": 60 * gb,
                     Self.home: 55 * gb, Self.home + "/Library": 25 * gb]
        let changes = GrowthAnalyzer.explain(latest: latest, latestRows: after, baseline: baseline, baselineRows: before)
        // The home folder is the baseline's root (never listed); Applications and /Users weren't measured before.
        #expect(changes.map(\.path) == [Self.home + "/Library"])
        #expect(GrowthAnalyzer.depth(of: Self.home + "/Library", in: latest) == 3)
        #expect(GrowthAnalyzer.depth(of: Self.home + "/Library", in: baseline) == 1)
        #expect(GrowthAnalyzer.depth(of: "/Applications", in: baseline) == nil)
    }

    // MARK: Baseline

    @Test func baselineFollowsThePeriodAndShowsItsRealDate() {
        let now = Date()
        let latest = Self.session(5, now: now)
        let sessions = [latest, Self.session(4, daysAgo: 2, now: now), Self.session(3, daysAgo: 9, now: now),
                        Self.session(2, daysAgo: 40, now: now), Self.session(1, daysAgo: 50, now: now)]
        #expect(GrowthAnalyzer.baseline(for: latest, among: sessions, period: .sinceLastScan, now: now)?.id == 4)
        #expect(GrowthAnalyzer.baseline(for: latest, among: sessions, period: .week, now: now)?.id == 3)
        #expect(GrowthAnalyzer.baseline(for: latest, among: sessions, period: .month, now: now)?.id == 2)
        // No scan is three months old: the oldest one is used (and its date shown).
        #expect(GrowthAnalyzer.baseline(for: latest, among: sessions, period: .threeMonths, now: now)?.id == 1)
        #expect(GrowthAnalyzer.baseline(for: Self.session(1, now: now), among: sessions, period: .week, now: now) == nil)
    }

    @Test func baselinePrefersScansThatMeasuredEverything() {
        let latest = Self.session(4, roots: Self.homeRoot)
        let other = Self.session(3, roots: [ScanRoot(path: "/Volumes/Backup", kind: .externalVolume)])
        let partial = Self.session(2, roots: [ScanRoot(path: Self.home + "/Documents", kind: .folder)])
        let disk = Self.session(1, roots: Self.diskRoot)
        let sessions = [latest, other, partial, disk]
        // The whole-disk scan measured the home folder; the Documents-only scan measured part of it.
        #expect(GrowthAnalyzer.baseline(for: latest, among: sessions, period: .sinceLastScan)?.id == 1)
        #expect(GrowthAnalyzer.baseline(for: latest, among: [latest, other, partial], period: .sinceLastScan)?.id == 2)
        #expect(GrowthAnalyzer.baseline(for: latest, among: [latest, other], period: .sinceLastScan) == nil)
    }

    // MARK: Store and scanner

    @Test func scannerRecordsLargeDeepFoldersOnly() async throws {
        let f = try Fixture()
        try f.file("a/b/c/big.bin", size: Int(GrowthAnalyzer.detailMinimum) + 1_000_000)
        try f.file("a/b/small/x.bin", size: 50_000)
        try f.file("top/x.bin", size: 10)
        let url = f.databaseURL()
        let session = try await StorageScanner(databaseURL: url, home: f.path)
            .scan(ScanConfiguration(roots: [ScanRoot(path: f.path, kind: .folder)], smallFileThreshold: 1024)) { _ in }
        let store = try LocalStore(url: url)
        let rows = try await store.summaryRows(sessionID: session.id)
        #expect(Set(rows.keys) == [f.path, f.path("a"), f.path("top"), f.path("a/b"), f.path("a/b/c")])
        #expect(try await store.trendSessions().first?.detailMinimum == GrowthAnalyzer.detailMinimum)
    }

    /// A database as PureClean 1.0 left it (schema version 2), with one scan.
    private func oldDatabase(_ f: Fixture) throws -> URL {
        let url = f.databaseURL()
        let db = try SQLiteConnection(path: url.path)
        for migration in DatabaseSchema.migrations.prefix(2) { try db.execute(migration) }
        try db.execute("PRAGMA user_version = 2")
        try db.prepare("INSERT INTO scan_session(id, started_at, status, roots) VALUES (1, ?, 'completed', ?)")
            .run(.of(Date(timeIntervalSinceNow: -20 * 86_400)), .text(#"[{"kind":"home","path":"/Users/alex"}]"#))
        for (path, depth, size) in [(Self.home, 0, 50 * gb), (Self.home + "/Library", 1, 20 * gb)] {
            try db.prepare("INSERT INTO root_summary VALUES (1, ?, ?, ?, ?, 1)").run(.text(path), .of(depth), .int(size), .int(size))
        }
        return url
    }

    @Test func reportAfterUpdatingFromAnOlderVersion() async throws {
        let f = try Fixture()
        let url = try oldDatabase(f)
        let store = try LocalStore(url: url)
        #expect(try await store.trendSessions().first?.detailMinimum == nil)
        #expect(try await store.growthReport(period: .sinceLastScan) == nil)   // one scan: nothing to compare
        // A new scan (with detail) and a cleanup in between.
        let db = try SQLiteConnection(path: url.path)
        #expect(try DatabaseSchema.userVersion(db) == DatabaseSchema.currentVersion)
        try db.prepare("INSERT INTO scan_session(id, started_at, status, roots, summary_min_bytes) VALUES (2, ?, 'completed', ?, ?)")
            .run(.of(Date()), .text(#"[{"kind":"home","path":"/Users/alex"}]"#), .int(GrowthAnalyzer.detailMinimum))
        for (path, depth, size) in [(Self.home, 0, 58 * gb), (Self.home + "/Library", 1, 28 * gb),
                                    (Self.home + "/Library/Developer", 2, 7 * gb)] {
            try db.prepare("INSERT INTO root_summary VALUES (2, ?, ?, ?, ?, 1)").run(.text(path), .of(depth), .int(size), .int(size))
        }
        try db.prepare("""
            INSERT INTO cleanup_operation(plan_uuid, mode, title, started_at, status, bytes_trashed) VALUES ('x', 'smart', 't', ?, 'completed', ?)
            """).run(.of(Date(timeIntervalSinceNow: 60)), .int(3 * gb))
        let report = try #require(try await store.growthReport(period: .week))
        #expect(report.baseline.id == 1 && report.latest.id == 2)
        #expect(report.limitedDetail)
        #expect(report.changes.map(\.path) == [Self.home + "/Library"])        // Developer is unknown in 1.0's scan
        #expect(report.biggestGrowth?.delta == 8 * gb)
        #expect(report.trashedBytes == 3 * gb)
    }

    @Test func deepRowsAreKeptForTheNewestScansOnly() async throws {
        let f = try Fixture()
        let url = f.databaseURL()
        let store = try LocalStore(url: url)
        let db = try SQLiteConnection(path: url.path)
        for id in 1...5 {
            try db.prepare("INSERT INTO scan_session(id, started_at, status, roots, has_index) VALUES (?, 0, 'completed', '[]', 0)").run(.of(id))
            try db.prepare("INSERT INTO root_summary VALUES (?, '/a', 1, 1, 1, 1)").run(.of(id))
            try db.prepare("INSERT INTO root_summary VALUES (?, '/a/b/c', 3, 1, 1, 1)").run(.of(id))
        }
        try await store.pruneDetailedSummaries(keep: 2)
        for id in 1...5 {
            let rows = try await store.summaryRows(sessionID: Int64(id))
            #expect(rows["/a"] != nil)
            #expect((rows["/a/b/c"] != nil) == (id >= 4))
        }
    }
}

