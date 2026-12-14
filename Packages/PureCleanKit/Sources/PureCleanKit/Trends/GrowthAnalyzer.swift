import Foundation

/// How far back "What grew" compares.
public enum GrowthPeriod: String, CaseIterable, Sendable, Codable {
    case sinceLastScan
    case week
    case month
    case threeMonths

    /// The newest moment a baseline scan may have started, or nil for "the previous scan".
    public func cutoff(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .sinceLastScan: nil
        case .week: calendar.date(byAdding: .day, value: -7, to: now)
        case .month: calendar.date(byAdding: .month, value: -1, to: now)
        case .threeMonths: calendar.date(byAdding: .month, value: -3, to: now)
        }
    }
}

/// What a completed scan left for trends: its locations and how much detail its summary rows have.
public struct TrendSession: Sendable, Hashable, Identifiable {
    public var id: Int64
    public var startedAt: Date
    public var roots: [ScanRoot]
    public var excludedPaths: [String]
    /// Folders deeper than the top level were recorded when at least this large; nil for scans made
    /// before PureClean recorded them (only the scan root and its direct folders are known).
    public var detailMinimum: Int64?
    /// Whether the detailed index (files, every folder) is still stored.
    public var hasIndex: Bool

    public init(id: Int64, startedAt: Date, roots: [ScanRoot], excludedPaths: [String] = [],
                detailMinimum: Int64?, hasIndex: Bool = false) {
        self.id = id
        self.startedAt = startedAt
        self.roots = roots
        self.excludedPaths = excludedPaths
        self.detailMinimum = detailMinimum
        self.hasIndex = hasIndex
    }
}

/// One folder whose size changed between two scans.
public struct GrowthChange: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case grew
        case shrank
        /// Under the detail size (100 MB) in the baseline scan — new, or too small to be recorded.
        case appeared
        /// Under the detail size in the latest scan — removed, or now too small to be recorded.
        case fellBelow
    }

    public var id: String { path }
    public var path: String
    /// Size in the baseline scan; nil when it was under the detail size.
    public var before: Int64?
    /// Size in the latest scan; nil when it is under the detail size.
    public var after: Int64?
    public var kind: Kind

    /// Change in allocated bytes (an unknown side under the detail size counts as zero).
    public var delta: Int64 { (after ?? 0) - (before ?? 0) }

    public init(path: String, before: Int64?, after: Int64?, kind: Kind) {
        self.path = path
        self.before = before
        self.after = after
        self.kind = kind
    }
}

/// "What grew" between a baseline scan and the latest one.
public struct GrowthReport: Sendable, Hashable {
    public var period: GrowthPeriod
    public var latest: TrendSession
    public var baseline: TrendSession
    /// The folders that explain the change, largest first.
    public var changes: [GrowthChange]
    /// Files of at least 500 MB created after the baseline scan started, largest first.
    public var newLargeFiles: [FileRecord]
    /// Bytes PureClean moved to the Trash in the period that the comparison reflects.
    public var trashedBytes: Int64
    /// One of the two scans predates detailed summaries, so only top-level folders are compared.
    public var limitedDetail: Bool

    public init(period: GrowthPeriod, latest: TrendSession, baseline: TrendSession, changes: [GrowthChange],
                newLargeFiles: [FileRecord] = [], trashedBytes: Int64 = 0, limitedDetail: Bool) {
        self.period = period
        self.latest = latest
        self.baseline = baseline
        self.changes = changes
        self.newLargeFiles = newLargeFiles
        self.trashedBytes = trashedBytes
        self.limitedDetail = limitedDetail
    }

    /// The single largest growth, if any.
    public var biggestGrowth: GrowthChange? { changes.filter { $0.delta > 0 }.max { $0.delta < $1.delta } }
}

/// Explains storage growth from the summary rows scans keep. Pure: works on plain dictionaries.
public enum GrowthAnalyzer {
    /// Changes smaller than this are not listed.
    public static let minimumChange: Int64 = 200_000_000
    /// Folders below the top level are recorded by the scanner when at least this large.
    public static let detailMinimum: Int64 = 100_000_000
    /// The deepest level (counted from the scan root) the scanner records.
    public static let maxDetailDepth = 8
    /// A folder is left out when the listed folders directly inside it explain this share of its change.
    static let explainedShare = 0.8

    // MARK: Coverage

    /// Depth of `path` below the session's scan root, or nil when the session didn't measure it
    /// (outside its roots, or inside a folder it excluded).
    public static func depth(of path: String, in session: TrendSession) -> Int? {
        let target = PathTools.dataVolumeForm(path)
        guard !session.excludedPaths.contains(where: { PathTools.isSameOrInside(target, PathTools.dataVolumeForm($0)) }) else { return nil }
        for root in session.roots {
            let base = PathTools.dataVolumeForm(root.path)
            if let relative = target == base ? [] : PathTools.relativeComponents(of: target, under: base) {
                return relative.count
            }
        }
        return nil
    }

    /// Whether two sessions measured any location in common.
    static func overlaps(_ a: TrendSession, _ b: TrendSession) -> Bool {
        a.roots.contains { ra in
            b.roots.contains { rb in
                let x = PathTools.dataVolumeForm(ra.path), y = PathTools.dataVolumeForm(rb.path)
                return PathTools.isSameOrInside(x, y) || PathTools.isSameOrInside(y, x)
            }
        }
    }

    /// Whether `a` measured every root of `b`.
    static func covers(_ a: TrendSession, _ b: TrendSession) -> Bool {
        b.roots.allSatisfy { root in depth(of: root.path, in: a) != nil }
    }

    // MARK: Baseline

    /// The scan to compare `latest` with: among earlier completed scans that measured some of the same
    /// places (preferring those that measured all of them), "since last scan" takes the newest; a
    /// period takes the newest that started at or before its cutoff, else the oldest available — its
    /// real date is shown, never the period's.
    public static func baseline(for latest: TrendSession, among sessions: [TrendSession], period: GrowthPeriod,
                                now: Date = Date()) -> TrendSession? {
        let earlier = sessions.filter { $0.id < latest.id && overlaps($0, latest) }.sorted { $0.id > $1.id }
        let covering = earlier.filter { covers($0, latest) }
        let pool = covering.isEmpty ? earlier : covering
        guard let cutoff = period.cutoff(from: now) else { return pool.first }
        return pool.first { $0.startedAt <= cutoff } ?? pool.last
    }

    // MARK: Explanation

    private enum Known {
        case exact(Int64)
        case belowDetail
    }

    /// What `rows` say about `path`: an exact size, "under the detail size", or nothing (nil).
    private static func known(_ path: String, rows: [String: Int64], session: TrendSession) -> Known? {
        if let size = rows[path] { return .exact(size) }
        guard let depth = depth(of: path, in: session), depth >= 1 else { return nil }
        // Absent rows mean something only where the scanner would have written one, under a parent it did.
        guard rows[(path as NSString).deletingLastPathComponent] != nil else { return nil }
        if depth == 1 { return .exact(0) }   // every top-level folder is recorded: it didn't exist
        guard let minimum = session.detailMinimum, minimum > 0, depth <= maxDetailDepth else { return nil }
        return .belowDetail
    }

    /// The folders that explain the change from `baseline` to `latest`. A folder is compared only where
    /// both scans measured it; a folder is left out when the listed folders directly inside it explain
    /// at least 80 % of its change in the same direction (so "Library +14 GB" gives way to the folders
    /// that actually grew).
    public static func explain(latest: TrendSession, latestRows: [String: Int64],
                               baseline: TrendSession, baselineRows: [String: Int64],
                               minimumChange: Int64 = minimumChange) -> [GrowthChange] {
        let exclusionChanges = Set(latest.excludedPaths.map(PathTools.dataVolumeForm))
            .symmetricDifference(baseline.excludedPaths.map(PathTools.dataVolumeForm))
        var changes: [String: GrowthChange] = [:]
        for path in Set(latestRows.keys).union(baselineRows.keys) {
            guard let latestDepth = depth(of: path, in: latest), let baselineDepth = depth(of: path, in: baseline),
                  latestDepth > 0, baselineDepth > 0 else { continue }
            // A folder holding something excluded in only one of the scans changed by the exclusion.
            let form = PathTools.dataVolumeForm(path)
            if exclusionChanges.contains(where: { PathTools.isSameOrInside($0, form) }) { continue }
            guard let after = known(path, rows: latestRows, session: latest),
                  let before = known(path, rows: baselineRows, session: baseline) else { continue }
            let change: GrowthChange
            switch (before, after) {
            case (.exact(let b), .exact(let a)):
                change = GrowthChange(path: path, before: b, after: a, kind: a >= b ? .grew : .shrank)
            case (.belowDetail, .exact(let a)):
                change = GrowthChange(path: path, before: nil, after: a, kind: .appeared)
            case (.exact(let b), .belowDetail):
                change = GrowthChange(path: path, before: b, after: nil, kind: .fellBelow)
            case (.belowDetail, .belowDetail):
                continue
            }
            if abs(change.delta) >= minimumChange { changes[path] = change }
        }
        var childDeltas: [String: (grew: Int64, shrank: Int64)] = [:]
        for change in changes.values {
            let parent = (change.path as NSString).deletingLastPathComponent
            var sums = childDeltas[parent] ?? (0, 0)
            if change.delta > 0 { sums.grew += change.delta } else { sums.shrank += change.delta }
            childDeltas[parent] = sums
        }
        return changes.values.filter { change in
            guard let sums = childDeltas[change.path] else { return true }
            let explained = change.delta > 0 ? sums.grew : sums.shrank
            return Double(abs(explained)) < explainedShare * Double(abs(change.delta))
        }
        .sorted { abs($0.delta) != abs($1.delta) ? abs($0.delta) > abs($1.delta) : $0.path < $1.path }
    }
}
