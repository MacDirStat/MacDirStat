import AppKit
import Sparkle
import DirStatCore

// Sparkle owns download, verification, installation and relaunch. Only the
// presentation is provided by its standard software-update window.
@MainActor
final class SignedUpdateDriver: NSObject, SPUUserDriver, SPUStandardUserDriverDelegate {
    private let host: Bundle
    private lazy var standard = SPUStandardUserDriver(hostBundle: host, delegate: self)
    private let isBusy: () -> Bool
    private var deferredPresentation: (() -> Void)?
    private var retryScheduled = false
    private var ordinaryUpdateVersion: String?
    private func presentWhenIdle(_ action: @escaping () -> Void) {
        deferredPresentation = action
        presentDeferredIfIdle()
    }
    private func presentDeferredIfIdle() {
        guard deferredPresentation != nil else { return }
        guard !isBusy(), NSApp.isActive, NSApp.modalWindow == nil,
              !NSApp.windows.contains(where: { $0.isVisible && $0.attachedSheet != nil }) else {
            guard !retryScheduled else { return }
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.retryScheduled = false
                self?.presentDeferredIfIdle()
            }
            return
        }
        let action = deferredPresentation
        deferredPresentation = nil
        action?()
    }
    init(host: Bundle, isBusy: @escaping () -> Bool) {
        self.host = host
        self.isBusy = isBusy
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(updateWindowBecameKey(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: nil)
    }

    // Cosmetic only: Sparkle 2.10.1 has no public setting for its inset notes box.
    // Scope the change to its update alert and leave unexpected view hierarchies alone.
    @objc private func updateWindowBecameKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow { styleReleaseNotes(in: window) }
    }
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
    private func releaseNotesBox(in window: NSWindow) -> NSBox? {
        guard window.frameAutosaveName == "SUUpdateAlert2",
              let controller = window.windowController,
              Bundle(for: type(of: controller)).bundleURL == Bundle(for: SPUStandardUserDriver.self).bundleURL,
              let content = window.contentView else { return nil }
        let boxes = descendants(content).compactMap { $0 as? NSBox }.filter { box in
            box.boxType == .custom && !box.isHidden && descendants(box).contains { $0 is NSScrollView }
        }
        return boxes.count == 1 ? boxes.first : nil
    }
    private func styleReleaseNotes(in window: NSWindow) {
        guard let box = releaseNotesBox(in: window) else { return }
        simplifyUpdateHeader(in: window)
        box.isTransparent = true
        box.borderWidth = 0
        box.fillColor = .clear
        box.cornerRadius = 0
        box.contentView?.layer?.cornerRadius = 0
        for scroll in descendants(box).compactMap({ $0 as? NSScrollView }) {
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            scroll.contentView.drawsBackground = false
            if let text = scroll.documentView as? NSTextView {
                text.backgroundColor = .clear
                text.drawsBackground = false
            }
        }
        box.needsDisplay = true
    }
    // Change only the normal English download prompt. Critical, informational,
    // already-downloaded and localized prompts retain Sparkle's own wording.
    private func simplifyUpdateHeader(in window: NSWindow) {
        guard let version = ordinaryUpdateVersion,
              let name = host.object(forInfoDictionaryKey: "CFBundleName") as? String,
              let current = host.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let content = window.contentView else { return }
        let fields = descendants(content).compactMap { $0 as? NSTextField }
        let title = "A new version of \(name) is available!"
        let description = "\(name) \(version) is now available—you have \(current). Would you like to download it now?"
        guard let heading = fields.first(where: { $0.stringValue == title }),
              let detail = fields.first(where: { $0.stringValue == description }) else { return }
        heading.stringValue = "\(name) \(version) is available"
        detail.stringValue = "You have version \(current)."
        heading.invalidateIntrinsicContentSize()
        detail.invalidateIntrinsicContentSize()
    }

    private func refreshNotesAppearance() {
        for window in NSApp.windows { styleReleaseNotes(in: window) }
    }

    // Sparkle supplies the complete formatted changelog just before displaying it.
    // Measure it with a separate layout manager, leaving Sparkle's text system intact.
    nonisolated func standardUserDriverWillShowReleaseNotesText(_ notes: NSAttributedString,
                                                    forUpdate update: SUAppcastItem,
                                                    withBundleDisplayVersion displayVersion: String,
                                                    bundleVersion: String) -> NSAttributedString? {
        // Sparkle invokes this delegate on the main thread after formatting.
        MainActor.assumeIsolated {
            DispatchQueue.main.async { [weak self] in self?.fitReleaseNotes(notes) }
        }
        return nil
    }
    private func fitReleaseNotes(_ notes: NSAttributedString) {
        guard let window = NSApp.windows.first(where: { releaseNotesBox(in: $0) != nil }),
              let box = releaseNotesBox(in: window),
              let scroll = descendants(box).compactMap({ $0 as? NSScrollView }).first,
              let text = scroll.documentView as? NSTextView,
              let screen = window.screen ?? NSScreen.main else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        // The pinned Sparkle nib has a 200pt minimum notes-height constraint.
        // Leave an unfamiliar layout alone rather than modifying unrelated constraints.
        let minimums = box.constraints.filter {
            $0.firstItem === box && $0.firstAttribute == .height &&
            $0.relation == .greaterThanOrEqual && $0.secondItem == nil && $0.constant == 200
        }
        guard minimums.count == 1, let minimum = minimums.first else { return }
        let inset = text.textContainerInset
        let width = scroll.contentSize.width - 2 * inset.width
        guard width > 40 else { return }
        let storage = NSTextStorage(attributedString: notes)
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = text.textContainer?.lineFragmentPadding ?? 5
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let measured = ceil(layout.usedRect(for: container).height) + 2 * inset.height + 8
        let overhead = window.frame.height - box.frame.height
        let visible = screen.visibleFrame
        let maxHeight = min(540, visible.height * 0.75)
        let targetNotes = min(max(44, measured + box.frame.height - scroll.frame.height),
                              max(44, maxHeight - overhead))
        minimum.constant = 44
        let targetHeight = overhead + targetNotes
        var frame = window.frame
        frame.origin.y += frame.height - targetHeight
        frame.size.height = targetHeight
        frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - targetHeight))
        window.setFrame(frame, display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        styleReleaseNotes(in: window)
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        standard.show(request, reply: reply)
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        standard.showUserInitiatedUpdateCheck(cancellation: cancellation)
    }
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // Use Sparkle's standard software-update window, including the complete notes.
        // Keep MacDirStat's idle check so an update does not interrupt an active scan.
        ordinaryUpdateVersion = state.stage == .notDownloaded && !item.isCriticalUpdate &&
            !item.isInformationOnlyUpdate && !item.isMajorUpgrade ? item.displayVersionString : nil
        presentWhenIdle { [weak self] in
            self?.standard.showUpdateFound(with: item, state: state, reply: reply)
            self?.refreshNotesAppearance()
            DispatchQueue.main.async { [weak self] in self?.refreshNotesAppearance() }
        }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        standard.showUpdateReleaseNotes(with: downloadData)
        refreshNotesAppearance()
    }
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
        standard.showUpdateReleaseNotesFailedToDownloadWithError(error)
    }
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        standard.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
    }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        standard.showUpdaterError(error, acknowledgement: acknowledgement)
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        standard.showDownloadInitiated(cancellation: cancellation)
    }
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        standard.showDownloadDidReceiveExpectedContentLength(length)
    }
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        standard.showDownloadDidReceiveData(ofLength: length)
    }
    func showDownloadDidStartExtractingUpdate() {
        standard.showDownloadDidStartExtractingUpdate()
    }
    func showExtractionReceivedProgress(_ progress: Double) {
        standard.showExtractionReceivedProgress(progress)
    }
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // The user explicitly requested installation. Never restart during a scan or Trash operation.
        if isBusy() {
            standard.showReady(toInstallAndRelaunch: { [weak self] choice in
                if choice == .install && self?.isBusy() == true { reply(.dismiss) }
                else { reply(choice) }
            })
        } else {
            reply(.install)
        }
    }
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        standard.showInstallingUpdate(withApplicationTerminated: terminated, retryTerminatingApplication: retryTerminatingApplication)
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        standard.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement)
    }
    func dismissUpdateInstallation() { deferredPresentation = nil; ordinaryUpdateVersion = nil; standard.dismissUpdateInstallation() }
    func showUpdateInFocus() { presentDeferredIfIdle(); standard.showUpdateInFocus(); refreshNotesAppearance() }
}
