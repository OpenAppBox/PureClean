import Darwin
import Foundation
import Testing
@testable import PureCleanKit

@Suite("Protection kinds")
struct ProtectionKindTests {
    @Test func errnoIsClassifiedByWhereTheItemLies() {
        #expect(ProtectionKind.classify(errno: EPERM, insideGrant: true) == .privacy)
        #expect(ProtectionKind.classify(errno: EPERM, insideGrant: false) == .sandbox)
        #expect(ProtectionKind.classify(errno: EACCES, insideGrant: true) == .permissions)
        #expect(ProtectionKind.classify(errno: EACCES, insideGrant: false) == .permissions)
        #expect(ProtectionKind.classify(errno: ENOENT, insideGrant: true) == nil)
    }

    @Test func foundationErrorsAreUnwrapped() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        #expect(ProtectionKind.classify(posix, insideGrant: true) == .privacy)
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                              userInfo: [NSUnderlyingErrorKey: posix])
        #expect(ProtectionKind.classify(wrapped, insideGrant: true) == .privacy)
        #expect(ProtectionKind.classify(wrapped, insideGrant: false) == .sandbox)
        let bare = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        #expect(ProtectionKind.classify(bare, insideGrant: true) == .permissions)
        #expect(ProtectionKind.classify(CocoaError(.fileNoSuchFile), insideGrant: true) == nil)
    }

    @Test func unreadableFolderMakesASizePartialWithItsRefusal() throws {
        let f = try Fixture()
        try f.file("app/readable/a.bin", size: 4_096)
        try f.file("app/locked/b.bin", size: 4_096)
        let locked = f.path("app/locked")
        chmod(locked, 0o000)
        defer { chmod(locked, 0o755) }

        let size = DirectorySizer.measure(f.path("app"))
        #expect(size.isPartial)
        #expect(size.deniedErrno == EACCES)
        #expect(size.fileCount == 1)

        let whole = DirectorySizer.measure(locked)
        #expect(whole.isPartial)
        #expect(whole.deniedErrno == EACCES)

        let fine = DirectorySizer.measure(f.path("app/readable"))
        #expect(!fine.isPartial)
        #expect(fine.deniedErrno == nil)
    }

    @Test func failedMovesSayWhichSettingHelps() throws {
        func candidate(_ source: CandidateSource) -> CleanupCandidate {
            CleanupCandidate(path: "/Users/me/Library/Application Support/X", title: "t", reason: "r", category: .appCache, risk: .low,
                             source: source, logicalSize: 1, allocatedSize: 1, itemCount: 1, modified: nil,
                             identity: FileIdentity(device: 1, inode: 1, type: .directory, ownerUID: getuid()), isPreselected: true)
        }
        let eperm = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let eacces = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        #expect(CleanupExecutor.explain(eperm, item: candidate(.rule(id: "x"))).protection == .privacy)
        #expect(CleanupExecutor.explain(eacces, item: candidate(.rule(id: "x"))).protection == .permissions)
        #expect(CleanupExecutor.explain(eperm, item: candidate(.uninstall(appPath: "/Applications/X.app", kind: .appBundle))).protection == .appManagement)
        #expect(CleanupExecutor.explain(CocoaError(.fileNoSuchFile), item: candidate(.rule(id: "x"))).protection == nil)
    }
}
