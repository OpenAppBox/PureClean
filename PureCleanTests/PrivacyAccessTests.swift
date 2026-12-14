import Darwin
import Foundation
import PureCleanKit
import Testing
@testable import PureClean

@MainActor
@Suite("Privacy access")
struct PrivacyAccessTests {
    @Test func becomingActiveChecksAtMostEveryFiveSeconds() {
        let privacy = PrivacyAccess()
        let start = Date()
        privacy.refresh(now: start)
        privacy.refreshIfDue(now: start.addingTimeInterval(1))
        privacy.refreshIfDue(now: start.addingTimeInterval(4.9))
        #expect(privacy.checkCount == 1)
        privacy.refreshIfDue(now: start.addingTimeInterval(5.1))
        #expect(privacy.checkCount == 2)
    }

    @Test func onlyRefusalsInsideAllowedFoldersCountAsPrivacy() {
        let model = AppModel()   // hosted tests: unsandboxed, so every folder counts as allowed
        var association = AppAssociation(path: PathTools.userHome + "/Library/Application Support/Firefox",
                                         kind: .applicationSupport, confidence: .confirmed, evidence: [])
        #expect(model.protection(of: association) == nil)
        association.deniedErrno = EPERM
        #expect(model.protection(of: association) == .privacy)
        var locked = association
        locked.deniedErrno = EACCES
        #expect(model.protection(of: locked) == .permissions)
        #expect(model.privacyProtectedCount([association, locked]) == 1)
    }

    @Test func fullDiskAccessHelpsOnlyWithPrivacyRefusals() {
        let privacy = PrivacyAccess()   // status unknown: not granted
        #expect(privacy.wouldHelp(.privacy))
        #expect(!privacy.wouldHelp(.permissions))
        #expect(!privacy.wouldHelp(.sandbox))
        #expect(!privacy.wouldHelp(nil))
    }
}
