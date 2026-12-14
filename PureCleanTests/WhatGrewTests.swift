import Foundation
import PureCleanKit
import Testing
@testable import PureClean

@MainActor
@Suite("What grew (app)")
struct WhatGrewTests {
    private let home = PathTools.userHome

    @Test func developerLocationsUseTheirKnownNames() {
        #expect(GrowthNames.title(for: home + "/Library/Developer/Xcode/DerivedData") == "DerivedData")
        #expect(GrowthNames.location(for: home + "/Library/Developer/Xcode/DerivedData") == "~/Library/Developer/Xcode")
    }

    @Test func appFoldersAreNamedAfterTheirApp() {
        // Finder is on every Mac; its name depends on the system language, never the identifier.
        let finder = GrowthNames.title(for: home + "/Library/Containers/com.apple.finder")
        #expect(!finder.isEmpty && finder != "com.apple.finder")
        // An identifier no installed app has keeps the folder's own name, as does any other folder.
        #expect(GrowthNames.title(for: home + "/Library/Containers/com.example.not-installed") == "com.example.not-installed")
        #expect(GrowthNames.title(for: home + "/Library/Group Containers/ABCDE12345.com.example.gone") == "ABCDE12345.com.example.gone")
        #expect(GrowthNames.title(for: home + "/Downloads") == "Downloads")
    }

    @Test func comparisonPeriodIsRemembered() {
        let suite = "com.openappbox.PureMac.tests.growth.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).growthPeriod == .sinceLastScan)
        AppSettings(defaults: defaults).growthPeriod = .month
        #expect(AppSettings(defaults: defaults).growthPeriod == .month)
        defaults.set("fortnight", forKey: "growthPeriod")     // unknown: back to the default
        #expect(AppSettings(defaults: defaults).growthPeriod == .sinceLastScan)
    }
}
