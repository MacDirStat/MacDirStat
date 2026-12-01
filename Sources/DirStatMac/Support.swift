import AppKit
import SwiftUI
import DirStatCore

/// A voluntary contribution, independent of all application functionality.
final class SupportCoordinator {
    static let shared = SupportCoordinator()
    private let defaults = UserDefaults.standard
    private let sessionsKey = "MacDirStat.support.sessions.v2"
    private let lastSessionKey = "MacDirStat.support.lastSession.v2"
    private let invitationsKey = "MacDirStat.support.invitations.v2"
    private let lastKey = "MacDirStat.support.lastShown"
    private let optOutKey = "MacDirStat.support.optOut"
    private let migrationKey = "MacDirStat.support.migrated.v2"
    private var completedThisSession = false
    private var shownThisLaunch = false
    private var panel: NSPanel?

    private var automated: Bool {
        let args = ProcessInfo.processInfo.arguments
        return ["--audit-output", "--scan-path", "--benchmark", "--preview-support"].contains { args.contains($0) }
    }

    private var paymentURL: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "MacDirStatSupportURL") as? String,
              let url = URL(string: raw), url.scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    private func migrate() {
        guard !defaults.bool(forKey: migrationKey) else { return }
        // Honour prior supporter status and opt-outs. Do not count old scans
        // as separate sessions when we have no session history.
        if defaults.bool(forKey: "supporter.verified.v1") { defaults.set(true, forKey: optOutKey) }
        if defaults.object(forKey: lastKey) is Date {
            defaults.set(max(1, defaults.integer(forKey: invitationsKey)), forKey: invitationsKey)
        }
        defaults.set(true, forKey: migrationKey)
    }

    func completedScan(fileCount: Int) {
        guard fileCount > 0, !automated else { return }
        migrate()
        if !completedThisSession {
            completedThisSession = true
            let now = Date()
            if SupportPolicy.shouldCountSession(lastCounted: defaults.object(forKey: lastSessionKey) as? Date, now: now) {
                defaults.set(min(SupportPolicy.minimumSessions, defaults.integer(forKey: sessionsKey) + 1), forKey: sessionsKey)
                defaults.set(now, forKey: lastSessionKey)
            }
        }
        inviteIfEligible()
    }

    func inviteIfEligible() {
        guard !automated, paymentURL != nil, NSApp.isActive, NSApp.modalWindow == nil,
              NSApp.keyWindow != nil, NSApp.keyWindow?.attachedSheet == nil, panel?.isVisible != true else { return }
        migrate()
        guard SupportPolicy.eligible(successfulSessions: defaults.integer(forKey: sessionsKey),
            completedThisSession: completedThisSession, optedOut: defaults.bool(forKey: optOutKey),
            invitations: defaults.integer(forKey: invitationsKey), lastShown: defaults.object(forKey: lastKey) as? Date,
            now: Date(), shownThisLaunch: shownThisLaunch) else { return }
        show(automatic: true)
    }

    /// Opening the payment page is not proof of payment. Suppress future
    /// invitations anyway rather than bothering someone who tried to support us.
    func openPayment() {
        if let url = paymentURL, NSWorkspace.shared.open(url) {
            defaults.set(true, forKey: optOutKey)
            panel?.close()
        } else {
            NSWorkspace.shared.open(URL(string: "https://macdirstat.com/support")!)
        }
    }

    func show(automatic: Bool = false) {
        if let panel, panel.isVisible { panel.makeKeyAndOrderFront(nil); return }
        let view = SupportView(configured: paymentURL != nil,
            onSupport: { [weak self] in self?.openPayment() },
            onContinue: { [weak self] in self?.panel?.close() },
            onOptOut: { [weak self] in
                guard let self else { return }
                self.defaults.set(true, forKey: self.optOutKey)
                self.panel?.close()
            })
        let controller = NSHostingController(rootView: view)
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 220),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Support MacDirStat"
        window.contentViewController = controller
        window.setContentSize(controller.view.fittingSize)
        window.isFloatingPanel = false
        window.hidesOnDeactivate = true
        window.isReleasedWhenClosed = false
        window.center()
        panel = window
        if automatic {
            shownThisLaunch = true
            defaults.set(Date(), forKey: lastKey)
            defaults.set(defaults.integer(forKey: invitationsKey) + 1, forKey: invitationsKey)
        }
        window.makeKeyAndOrderFront(nil)
    }
}

private struct SupportView: View {
    let configured: Bool
    let onSupport: () -> Void
    let onContinue: () -> Void
    let onOptOut: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 15) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high).frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 9) {
                    Text("Support MacDirStat").font(.headline)
                    Text("I built MacDirStat in my spare time and wanted to share it for free.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("If you've found it useful, you can buy me a coffee to support its development.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Thanks for using it!").fixedSize(horizontal: false, vertical: true)
                    Text("— Emil").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Don't ask again", action: onOptOut).buttonStyle(.link).font(.caption)
                Spacer()
                Button("Not now", action: onContinue).keyboardShortcut(.cancelAction)
                Button("Buy me a coffee", action: onSupport)
                    .buttonStyle(.borderedProminent).disabled(!configured)
            }
        }.padding(24).frame(width: 460)
    }
}
