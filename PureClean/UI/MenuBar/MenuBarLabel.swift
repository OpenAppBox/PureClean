import SwiftUI

/// The menu bar item: a disk icon and, if chosen, the startup disk's free space ("212 GB").
struct MenuBarLabel: View {
    let app: AppModel

    var body: some View {
        let free = app.diskSpace.freeBytes.map { ByteFormat.string($0, style: app.settings.byteStyle) }
        HStack(spacing: 4) {
            Image(systemName: "internaldrive")
            if app.settings.menuBarShowsFreeSpace, let free { Text(free).monospacedDigit() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(free.map { Text("PureClean, \($0) free") } ?? Text("PureClean"))
    }
}
