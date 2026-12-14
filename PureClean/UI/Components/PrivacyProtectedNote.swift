import SwiftUI

/// Explains that macOS privacy protection kept PureClean from reading or moving something, with
/// the button that opens the Full Disk Access settings. Shown only while Full Disk Access is off.
struct PrivacyProtectedNote: View {
    enum Context { case appData, cleanup }
    var context: Context = .appData
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.privacy.fullDiskAccess != .granted {
            HStack(alignment: .center, spacing: 12) {
                NoticeView(tone: .info, title: title,
                           message: "Allow Full Disk Access for PureClean. macOS may ask you to quit and reopen PureClean afterwards.")
                Button("Open Full Disk Access Settings") { SystemActions.openFullDiskAccessSettings() }
            }
        }
    }

    private var title: LocalizedStringKey {
        switch context {
        case .appData: "macOS protects some of this app’s data, so PureClean can’t fully measure or remove it."
        case .cleanup: "macOS privacy protection kept some items in place."
        }
    }
}
