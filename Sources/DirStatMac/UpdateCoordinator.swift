import AppKit
import Foundation
import DirStatCore

// Notifications only: no downloaded code is executed or installed by this class.
final class UpdateCoordinator {
    static let shared = UpdateCoordinator()
    static let enabledKey = "MacDirStat.automaticUpdateChecks"
    private let defaults = UserDefaults.standard
    private let lastAttemptKey = "MacDirStat.updateLastAttempt"
    private let skippedKey = "MacDirStat.updateSkippedVersion"
    private let laterKey = "MacDirStat.updateRemindAfter"
    private let repository = "emillambert/MacDirStat"
    private var checking = false
    private var timer: Timer?
    private var busyViews = Set<UUID>()
    private var pending: (UpdateRelease, Bool)?
    private var showing = false
    private var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    private var current: UpdateVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(UpdateVersion.init)
    }
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.check(manual: false)
            self?.presentIfIdle()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.check(manual: false) }
    }
    func setBusy(_ id: UUID, _ busy: Bool) {
        if busy { busyViews.insert(id) } else { busyViews.remove(id) }
        if !busy { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.presentIfIdle() } }
    }
    func check(manual: Bool) {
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
        alert.informativeText = "You have version \(current?.text ?? ""). Download the new version from GitHub. Your current app will not be replaced automatically."
        if let icon = NSApp.applicationIconImage { alert.icon = icon }
        let notes = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 150))
        notes.string = String((release.body ?? "See GitHub for release notes.").prefix(12000))
        notes.isEditable = false
        notes.font = .systemFont(ofSize: 12)
        notes.isVerticallyResizable = true
        notes.autoresizingMask = [.width]
        notes.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 150))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = notes
        alert.accessoryView = scroll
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
