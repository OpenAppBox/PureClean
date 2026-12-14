import AppKit
import ServiceManagement
import UserNotifications

/// App-level events SwiftUI has no API for: whether closing the window quits, the Dock icon while
/// PureClean lives in the menu bar, launches as a login item, folders dropped on the Dock icon and
/// clicks on notifications.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let app = AppModel()

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        app.launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        UNUserNotificationCenter.current().delegate = self
    }

    /// Closing the window quits PureClean, as in 1.0, unless it lives in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !app.settings.showMenuBarItem
    }

    /// A folder or disk dropped on the Dock icon, or opened with Finder's "Open With → PureClean".
    func application(_ application: NSApplication, open urls: [URL]) {
        app.droppedURLs = urls
        app.showMain()
    }

    /// A click on the Dock icon with no window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { app.showMain() }
        return true
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// The low-space warning opens Smart Clean.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == LowSpaceNotification.identifier else { return }
        await MainActor.run { self.app.showMain(section: .smartClean) }
    }

    /// Shown as a banner even while PureClean is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// "Open at login" through macOS's own login items (no helper app). Its state is read from macOS
/// every time, never stored, so changes made in System Settings show up as they are.
enum LoginItem {
    enum Status { case enabled, disabled, requiresApproval }

    static var status: Status {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .disabled
        }
    }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
