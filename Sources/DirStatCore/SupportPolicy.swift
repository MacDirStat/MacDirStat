import Foundation

/// Local-only policy: a session counts once, after a successful nonempty scan.
public enum SupportPolicy {
    public static let minimumSessions = 3
    public static let minimumSessionSpacing: TimeInterval = 30 * 60
    public static let reminderInterval: TimeInterval = 90 * 24 * 60 * 60
    public static let maximumInvitations = 2

    public static func shouldCountSession(lastCounted: Date?, now: Date) -> Bool {
        guard let lastCounted else { return true }
        return now.timeIntervalSince(lastCounted) >= minimumSessionSpacing
    }

    public static func eligible(successfulSessions: Int, completedThisSession: Bool,
                                optedOut: Bool, invitations: Int, lastShown: Date?,
                                now: Date, shownThisLaunch: Bool) -> Bool {
        guard successfulSessions >= minimumSessions, completedThisSession,
              !optedOut, !shownThisLaunch, invitations < maximumInvitations else { return false }
        guard let lastShown else { return invitations == 0 }
        return now.timeIntervalSince(lastShown) >= reminderInterval
    }
}
