import AppKit
import Foundation
import Observation
import PureCleanKit
import UserNotifications

/// When to warn about low free space: once when free space drops below the threshold, then not
/// again until it has risen clearly above it (so hovering around the line doesn't repeat the
/// warning), and never more than once a day.
struct LowSpaceRule: Equatable {
    var threshold: Int64
    static let minimumInterval: TimeInterval = 24 * 60 * 60

    struct State: Equatable {
        /// Ready to warn the next time free space is below the threshold.
        var armed = true
        var lastAlert: Date?
    }

    /// Free space above which the warning is ready again: the threshold plus 25 % of it, at least 5 GB.
    var rearmLevel: Int64 { threshold + max(5_000_000_000, threshold / 4) }

    /// Updates `state` for a new reading; returns whether to warn now.
    func evaluate(free: Int64, now: Date, state: inout State) -> Bool {
        if !state.armed, free > rearmLevel { state.armed = true }
        guard state.armed, free < threshold else { return false }
        if let last = state.lastAlert, now.timeIntervalSince(last) < Self.minimumInterval { return false }
        state.armed = false
        state.lastAlert = now
        return true
    }
}

/// Free space on the startup disk, for the menu bar item and the low-space warning. Read every
/// 5 minutes while PureClean runs, on wake, and after scans and cleanups. Nothing runs when
/// PureClean isn't running.
@Observable
final class DiskSpaceMonitor {
    private(set) var volume: VolumeInfo?
    /// Free space as Finder shows it (purgeable space included).
    var freeBytes: Int64? { volume.flatMap { $0.availableForImportantUsage ?? $0.availableCapacity } }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let read: () -> VolumeInfo?
    @ObservationIgnored private let notify: (Int64, ByteStyle) -> Void
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    static let refreshInterval: TimeInterval = 5 * 60
    private static let armedKey = "lowSpaceArmed"
    private static let lastAlertKey = "lowSpaceLastAlert"

    init(settings: AppSettings, defaults: UserDefaults = .standard,
         read: @escaping () -> VolumeInfo? = { VolumeInspector.volume(containing: URL(fileURLWithPath: "/")) },
         notify: @escaping (Int64, ByteStyle) -> Void = { LowSpaceNotification.post(free: $0, style: $1) }) {
        self.settings = settings
        self.defaults = defaults
        self.read = read
        self.notify = notify
    }

    func start() {
        refresh()
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh(now: Date = Date()) {
        volume = read()
        guard settings.lowSpaceAlertEnabled, let free = freeBytes else { return }
        var state = alertState
        if LowSpaceRule(threshold: settings.lowSpaceThreshold).evaluate(free: free, now: now, state: &state) {
            notify(free, settings.byteStyle)
        }
        alertState = state
    }

    /// A new threshold or a re-enabled warning starts ready to warn (the once-a-day limit stays).
    func alertSettingsChanged() {
        var state = alertState
        state.armed = true
        alertState = state
    }

    var alertState: LowSpaceRule.State {
        get {
            LowSpaceRule.State(armed: defaults.object(forKey: Self.armedKey) as? Bool ?? true,
                               lastAlert: defaults.object(forKey: Self.lastAlertKey) as? Date)
        }
        set {
            defaults.set(newValue.armed, forKey: Self.armedKey)
            defaults.set(newValue.lastAlert, forKey: Self.lastAlertKey)
        }
    }
}

/// The low-space notification. Permission is asked for only when the user turns the warning on.
enum LowSpaceNotification {
    nonisolated static let identifier = "lowSpace"

    /// Asks for permission to show notifications; returns whether they are allowed.
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    static func post(free: Int64, style: ByteStyle) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your startup disk is almost full")
        content.body = String(localized: "\(ByteFormat.string(free, style: style)) free. Review what can be freed.")
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
