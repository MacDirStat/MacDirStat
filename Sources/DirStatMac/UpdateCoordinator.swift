import AppKit
import Foundation
import DirStatCore
import Sparkle

// Signed installations are delegated to Sparkle; legacy notification-only builds remain safe.
@MainActor
final class UpdateCoordinator {
    static let shared = UpdateCoordinator()
    static let enabledKey = "MacDirStat.automaticUpdateChecks"
    private let defaults = UserDefaults.standard
    private let lastAttemptKey = "MacDirStat.updateLastAttempt"
    private let skippedKey = "MacDirStat.updateSkippedVersion"
    private let laterKey = "MacDirStat.updateRemindAfter"
    private let repository = "MacDirStat/MacDirStat"
    private var signedUpdater: SPUUpdater?
    private var signedDriver: SignedUpdateDriver?
    private var checkedSignedConfiguration = false
    private var checking = false
    private var timer: Timer?
    private var busyViews = Set<UUID>()
    private var pending: (UpdateRelease, Bool)?
    private var showing = false
    private var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    private var current: UpdateVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(UpdateVersion.init)
    }
    private var signedConfigurationRequested: Bool {
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil ||
        Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
    }
    private var signedConfigurationPresent: Bool {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              let data = Data(base64Encoded: key), data.count == 32,
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: feed),
              (Bundle.main.object(forInfoDictionaryKey: "SUVerifyUpdateBeforeExtraction") as? Bool) == true else { return false }
        // Only HTTPS in distributed builds; a dedicated local test bundle can use loopback.
        return (url.absoluteString == "https://github.com/MacDirStat/MacDirStat/releases/latest/download/appcast.xml" && Bundle.main.bundleIdentifier == "local.dirstat.mac") ||
            (Bundle.main.bundleIdentifier == "local.dirstat.mac.updatertest" && url.scheme == "http" && url.host == "127.0.0.1")
    }
    private func configureSignedUpdater() {
        guard !checkedSignedConfiguration else { return }
        checkedSignedConfiguration = true
        guard signedConfigurationPresent else { return }
        let driver = SignedUpdateDriver(host: .main, isBusy: { [weak self] in !(self?.busyViews.isEmpty ?? true) })
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        updater.automaticallyChecksForUpdates = enabled
        updater.automaticallyDownloadsUpdates = false
        do {
            try updater.start()
            signedDriver = driver
            signedUpdater = updater
        } catch {
            NSLog("MacDirStat signed updater configuration failed: %@", error.localizedDescription)
        }
    }
    func preferenceChanged() {
        signedUpdater?.automaticallyChecksForUpdates = enabled
    }
    func start() {
        configureSignedUpdater()
        if signedUpdater != nil { return }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.check(manual: false)
                self?.presentIfIdle()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.check(manual: false) }
    }
    func setBusy(_ id: UUID, _ busy: Bool) {
        if busy { busyViews.insert(id) } else { busyViews.remove(id) }
        if !busy { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.presentIfIdle() } }
    }
    func check(manual: Bool) {
        configureSignedUpdater()
        if let signedUpdater {
            if manual { signedUpdater.checkForUpdates() }
            return
        }
        // Never silently downgrade a configured signed updater to an unsigned installer.
        if signedConfigurationRequested {
            if manual { message("The signed updater could not start. Please contact MacDirStat support.") }
            return
        }
        guard !checking, let current else { return }
        if !manual {
            guard UpdatePolicy.shouldCheck(enabled: enabled, lastAttempt: defaults.object(forKey: lastAttemptKey) as? Date, now: Date()) else { return }
            if let later = defaults.object(forKey: laterKey) as? Date, later > Date() { return }
        }
        checking = true
        defaults.set(Date(), forKey: lastAttemptKey)
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacDirStat/\(current.text)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.checking = false
                let status = (response as? HTTPURLResponse)?.statusCode
                guard error == nil, status == 200, let data,
                      let release = try? JSONDecoder().decode(UpdateRelease.self, from: data),
                      let version = release.version else {
                    if manual { self.message(status == 404 ? "No stable release is published yet." : "Unable to check for updates. Try again later.") }
                    return
                }
                guard version > current else {
                    if manual { self.message("MacDirStat \(current.text) is up to date.") }
                    return
                }
                if !manual && (!self.enabled || self.defaults.string(forKey: self.skippedKey) == version.text) { return }
                self.pending = (release, manual)
                self.presentIfIdle()
            }
        }.resume()
    }
    private func message(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "MacDirStat Updates"
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    private func presentIfIdle() {
        guard !showing, let (release, manual) = pending, let version = release.version,
              busyViews.isEmpty, NSApp.isActive, NSApp.modalWindow == nil,
              !NSApp.windows.contains(where: { $0.isVisible && $0.attachedSheet != nil }) else { return }
        pending = nil
        if !manual && (!enabled || defaults.string(forKey: skippedKey) == version.text) { return }
        showing = true
        defer { showing = false }
        let alert = NSAlert()
        alert.messageText = "MacDirStat \(version.text) is available"
        let notes = UpdatePolicy.releaseNotesText(release.body)
        alert.informativeText = "You have version \(current?.text ?? "")." + "\n\n" + notes
        if let icon = NSApp.applicationIconImage { alert.icon = icon }
        alert.addButton(withTitle: "View Release & Download")
        alert.addButton(withTitle: "Remind Me Later")
        alert.addButton(withTitle: "Skip This Version")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            // Use the known repository, never a URL supplied by release metadata.
            NSWorkspace.shared.open(URL(string: "https://github.com/\(repository)/releases/tag/\(release.tag_name)")!)
        case .alertThirdButtonReturn:
            defaults.set(version.text, forKey: skippedKey)
        default:
            defaults.set(Date().addingTimeInterval(UpdatePolicy.interval), forKey: laterKey)
        }
    }
}
