import Foundation
import PureCleanKit
import Testing
@testable import PureClean

@MainActor
@Suite("Menu bar and low-space warning")
struct MenuBarTests {
    private let gb: Int64 = 1_000_000_000
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func warnsOnceWhenFreeSpaceDropsBelowTheThreshold() {
        let rule = LowSpaceRule(threshold: 10 * gb)
        var state = LowSpaceRule.State()
        #expect(!rule.evaluate(free: 30 * gb, now: start, state: &state))
        #expect(rule.evaluate(free: 9 * gb, now: start, state: &state))
        #expect(!state.armed)
        // Still low, days later: no repeat until free space has risen clearly above the line.
        #expect(!rule.evaluate(free: 8 * gb, now: start.addingTimeInterval(3 * 86_400), state: &state))
    }

    @Test func rearmsOnlyAboveTheMargin() {
        let rule = LowSpaceRule(threshold: 10 * gb)
        #expect(rule.rearmLevel == 15 * gb)                                 // 5 GB minimum margin
        #expect(LowSpaceRule(threshold: 50 * gb).rearmLevel == 62_500_000_000) // 25 % above 20 GB
        var state = LowSpaceRule.State()
        _ = rule.evaluate(free: 9 * gb, now: start, state: &state)
        _ = rule.evaluate(free: 14 * gb, now: start.addingTimeInterval(2 * 86_400), state: &state)
        #expect(!state.armed)                                                // 14 GB: hovering, not re-armed
        #expect(!rule.evaluate(free: 9 * gb, now: start.addingTimeInterval(3 * 86_400), state: &state))
        _ = rule.evaluate(free: 16 * gb, now: start.addingTimeInterval(4 * 86_400), state: &state)
        #expect(state.armed)
        #expect(rule.evaluate(free: 9 * gb, now: start.addingTimeInterval(5 * 86_400), state: &state))
    }

    @Test func warnsAtMostOncePerDay() {
        let rule = LowSpaceRule(threshold: 10 * gb)
        var state = LowSpaceRule.State()
        #expect(rule.evaluate(free: 9 * gb, now: start, state: &state))
        _ = rule.evaluate(free: 20 * gb, now: start.addingTimeInterval(3_600), state: &state)   // re-armed
        #expect(!rule.evaluate(free: 9 * gb, now: start.addingTimeInterval(7_200), state: &state))
        #expect(state.armed)                                                 // waits for the day to pass
        #expect(rule.evaluate(free: 9 * gb, now: start.addingTimeInterval(86_401), state: &state))
    }

    @Test func monitorWarnsOnlyWhenEnabledAndRearmsOnNewThreshold() {
        let suite = "com.openappbox.PureMac.tests.menubar.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        var free: Int64 = 8 * gb
        var warnings: [Int64] = []
        let monitor = DiskSpaceMonitor(settings: settings, defaults: defaults,
                                       read: { [gb] in VolumeInfo.fixture(free: free, total: 500 * gb) },
                                       notify: { bytes, _ in warnings.append(bytes) })

        monitor.refresh(now: start)
        #expect(monitor.freeBytes == 8 * gb)
        #expect(warnings.isEmpty)                         // the warning is off by default

        settings.lowSpaceAlertEnabled = true
        monitor.refresh(now: start)
        #expect(warnings == [8 * gb])
        monitor.refresh(now: start.addingTimeInterval(60))
        #expect(warnings.count == 1)

        // Lowering the threshold below the current free space, then dropping below it, warns again
        // once the day has passed.
        settings.lowSpaceThresholdGB = 5
        monitor.alertSettingsChanged()
        free = 4 * gb
        monitor.refresh(now: start.addingTimeInterval(86_500))
        #expect(warnings == [8 * gb, 4 * gb])
    }

    @Test func settingsRoundTrip() {
        let suite = "com.openappbox.PureMac.tests.menubar.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let fresh = AppSettings(defaults: defaults)
        #expect(!fresh.showMenuBarItem && fresh.menuBarShowsFreeSpace && !fresh.lowSpaceAlertEnabled)
        #expect(fresh.lowSpaceThresholdGB == 10)
        fresh.showMenuBarItem = true
        fresh.menuBarShowsFreeSpace = false
        fresh.lowSpaceAlertEnabled = true
        fresh.lowSpaceThresholdGB = 20
        let reread = AppSettings(defaults: defaults)
        #expect(reread.showMenuBarItem && !reread.menuBarShowsFreeSpace && reread.lowSpaceAlertEnabled)
        #expect(reread.lowSpaceThreshold == 20 * gb)
        defaults.set(7, forKey: "lowSpaceThresholdGB")    // not offered: back to the default
        #expect(AppSettings(defaults: defaults).lowSpaceThresholdGB == 10)
    }

    @Test func showMainOpensTheWindowOnASection() {
        let model = AppModel()
        var opened = 0
        model.openMainWindow = { opened += 1 }
        model.showMain(section: .smartClean)
        #expect(model.pendingSection == .smartClean)
        #expect(opened == 1)
    }

    @Test func loginLaunchHidesTheWindowOnlyWithTheMenuBarItem() {
        let model = AppModel()
        model.launchedAtLogin = true
        model.settings.showMenuBarItem = false
        #expect(!model.shouldHideWindowAfterLoginLaunch())
        model.launchedAtLogin = true
        model.settings.showMenuBarItem = true
        #expect(model.shouldHideWindowAfterLoginLaunch())
        #expect(!model.shouldHideWindowAfterLoginLaunch())   // only the first appearance
        model.settings.showMenuBarItem = false
    }
}

extension VolumeInfo {
    static func fixture(free: Int64, total: Int64) -> VolumeInfo {
        VolumeInfo(url: URL(fileURLWithPath: "/"), name: "Macintosh HD", totalCapacity: total, availableCapacity: free,
                   availableForImportantUsage: free, fileSystemType: "APFS", isInternal: true, isRemovable: false,
                   isEjectable: false, isLocal: true, isReadOnly: false, isRootFileSystem: true, deviceID: 1)
    }
}
