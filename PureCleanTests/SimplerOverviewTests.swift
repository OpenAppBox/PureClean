import Foundation
import SwiftUI
import Testing
@testable import PureClean

/// The simpler Overview: Details sections that remember their state, the "Show details" setting
/// and the sidebar's order.
@MainActor
@Suite("Simpler Overview")
struct SimplerOverviewTests {
    private func freshDefaults() -> (UserDefaults, String) {
        let suite = "com.openappbox.PureMac.tests.overview.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func detailsFollowTheSettingUntilChangedByHand() {
        // Never touched: closed, or open with "Show details".
        #expect(!DetailsDisclosure<EmptyViewStandIn>.isExpanded(stored: nil, showDetails: false))
        #expect(DetailsDisclosure<EmptyViewStandIn>.isExpanded(stored: nil, showDetails: true))
        // Opened or closed by hand: that choice wins.
        #expect(DetailsDisclosure<EmptyViewStandIn>.isExpanded(stored: true, showDetails: false))
        #expect(!DetailsDisclosure<EmptyViewStandIn>.isExpanded(stored: false, showDetails: true))
    }

    @Test func showDetailsIsOffByDefaultAndPersists() {
        let (defaults, suite) = freshDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.showDetails)
        settings.showDetails = true
        #expect(AppSettings(defaults: defaults).showDetails)
    }

    @Test func turningShowDetailsOnResetsSectionsLeftOpenOrClosed() {
        let (defaults, suite) = freshDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: OverviewDetails.diskKey)
        defaults.set(true, forKey: OverviewDetails.scanKey)
        let settings = AppSettings(defaults: defaults)
        settings.showDetails = true
        #expect(defaults.object(forKey: OverviewDetails.diskKey) == nil)
        #expect(defaults.object(forKey: OverviewDetails.scanKey) == nil)
        #expect(AppSettings.detailsSectionKeys.count == 2)
    }

    @Test func sidebarPutsEverydayCleaningFirst() {
        let sections = SidebarItem.sections.map(\.items)
        #expect(sections == [
            [.overview, .smartClean, .applications, .orphans],
            [.explorer, .duplicates, .developer, .performance],
            [.history],
        ])
        // Every page appears exactly once.
        #expect(sections.flatMap { $0 }.sorted { $0.rawValue < $1.rawValue } == SidebarItem.allCases.sorted { $0.rawValue < $1.rawValue })
    }
}

private struct EmptyViewStandIn: View {
    var body: some View { EmptyView() }
}
