import Foundation
import XCTest
@testable import DirStatCore

final class SupportPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func eligible(
        _ sessions: Int = 3,
        completed: Bool = true,
        optedOut: Bool = false,
        invitations: Int = 0,
        lastShown: Date? = nil,
        shown: Bool = false
    ) -> Bool {
        SupportPolicy.eligible(
            successfulSessions: sessions,
            completedThisSession: completed,
            optedOut: optedOut,
            invitations: invitations,
            lastShown: lastShown,
            now: now,
            shownThisLaunch: shown
        )
    }

    func testInvitationEligibility() {
        XCTAssertFalse(eligible(0))
        XCTAssertFalse(eligible(1))
        XCTAssertFalse(eligible(2))
        XCTAssertTrue(eligible())
        XCTAssertFalse(eligible(completed: false))
        XCTAssertFalse(eligible(optedOut: true))
        XCTAssertFalse(eligible(shown: true))
    }

    func testReminderIntervalAndInvitationLimit() {
        let old = now.addingTimeInterval(-SupportPolicy.reminderInterval)
        XCTAssertFalse(eligible(invitations: 1, lastShown: now))
        XCTAssertFalse(eligible(invitations: 1, lastShown: old.addingTimeInterval(1)))
        XCTAssertTrue(eligible(invitations: 1, lastShown: old))
        XCTAssertFalse(eligible(invitations: 2, lastShown: old))
        XCTAssertFalse(eligible(invitations: 1))
        XCTAssertFalse(eligible(invitations: 1, lastShown: now.addingTimeInterval(100)))
    }

    func testSessionCountingInterval() {
        XCTAssertTrue(SupportPolicy.shouldCountSession(lastCounted: nil, now: now))
        XCTAssertFalse(SupportPolicy.shouldCountSession(lastCounted: now, now: now))
        XCTAssertFalse(SupportPolicy.shouldCountSession(lastCounted: now.addingTimeInterval(-1799), now: now))
        XCTAssertTrue(SupportPolicy.shouldCountSession(lastCounted: now.addingTimeInterval(-1800), now: now))
        XCTAssertFalse(SupportPolicy.shouldCountSession(lastCounted: now.addingTimeInterval(10), now: now))
    }
}
