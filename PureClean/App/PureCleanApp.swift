import PureCleanKit
import SwiftUI

@main
struct PureCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var app: AppModel { delegate.app }

    init() {
        AppLanguage.applyWritingDirection()
    }

    var body: some Scene {
        Window("PureClean", id: "main") {
            RootView()
                .environment(app)
                .environment(\.byteStyle, app.settings.byteStyle)
                .environment(\.appReducesMotion, app.settings.reduceAnimations)
                .preferredColorScheme(app.settings.appearance.colorScheme)
                .frame(minWidth: 1040, minHeight: 680)
                .modifier(MainWindowLifecycle(app: app))
                .modifier(FullScreenToolbarOnHover())
        }
        .defaultSize(width: 1280, height: 840)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutCommand()
            }
            CommandGroup(after: .appSettings) {
                PermissionsCommand()
            }
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Scan") {
                Button("Scan Now") { app.scan.start() }
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(app.scan.isBusy || app.store == nil || app.subscription.isLocked)
                Button("Cancel Scan") { app.scan.cancel() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(app.scan.phase != .scanning)
            }
            CommandGroup(replacing: .help) {
                Link("PureClean Help", destination: Brand.websiteURL)
            }
        }

        Window("About PureClean", id: "about") {
            AboutView()
                .environment(app)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environment(app)
                .environment(\.byteStyle, app.settings.byteStyle)
                .environment(\.appReducesMotion, app.settings.reduceAnimations)
                .preferredColorScheme(app.settings.appearance.colorScheme)
        }

        MenuBarExtra(isInserted: Binding(get: { app.settings.showMenuBarItem }, set: { app.setMenuBarItem($0) })) {
            MenuBarPanel()
                .environment(app)
                .environment(\.byteStyle, app.settings.byteStyle)
                .preferredColorScheme(app.settings.appearance.colorScheme)
        } label: {
            MenuBarLabel(app: app)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct AboutCommand: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("About PureClean") { openWindow(id: "about") }
    }
}

/// In full screen macOS draws the toolbar on a gray strip of its own that the backdrop can't
/// reach. Shown only when the pointer reaches the top edge, the backdrop fills the whole screen.
/// (macOS reads this when the window enters full screen, not when it reopens a window that was
/// left in full screen by a force quit or Quit and Keep Windows.)
private struct FullScreenToolbarOnHover: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.windowToolbarFullScreenVisibility(.onHover)
        } else {
            content
        }
    }
}

/// Tells the app model when the main window opens and closes (Dock icon, menu bar), hands it the
/// action that reopens the window, and keeps the window closed after a launch at login.
private struct MainWindowLifecycle: ViewModifier {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content
            .onAppear {
                app.openMainWindow = { openWindow(id: "main") }
                if app.shouldHideWindowAfterLoginLaunch() {
                    dismissWindow(id: "main")
                    NSApp.setActivationPolicy(.accessory)
                } else {
                    app.mainWindowDidAppear()
                }
            }
            .onDisappear { app.mainWindowDidDisappear() }
    }
}

/// PureClean → Permissions…: opens Settings at the Permissions pane.
private struct PermissionsCommand: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Permissions…") {
            UserDefaults.standard.set(SettingsPane.permissions.rawValue, forKey: "settingsPane")
            openSettings()
        }
    }
}
