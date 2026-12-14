import StoreKit
import Testing
@testable import PureClean

@MainActor
@Suite("Free week")
struct FreeWeekTests {
    @Test func oneWeekTrialIsRecognizedInWeeksOrDays() {
        #expect(SubscribeView.isOneWeek(.week, 1))
        #expect(SubscribeView.isOneWeek(.day, 7))
        #expect(!SubscribeView.isOneWeek(.day, 3))
        #expect(!SubscribeView.isOneWeek(.week, 2))
        #expect(!SubscribeView.isOneWeek(.day, 14))
        #expect(!SubscribeView.isOneWeek(.month, 1))
    }
}
