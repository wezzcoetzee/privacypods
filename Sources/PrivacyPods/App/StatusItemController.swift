import AppKit
import Observation

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let coordinator: AppCoordinator
    /// Internal so the UI snapshot harness can open the menu exactly as a click would.
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let windows: WindowController

    private let menu = NSMenu()
    private let statusLineItem = NSMenuItem()
    /// AppKit draws disabled items in the tertiary colour whatever the attributed title says, so the status line is a plain label.
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private static let detailWidth: CGFloat = 260
    private var transientItems: [NSMenuItem] = []
    private let pauseItem = NSMenuItem(title: "Pause", action: nil, keyEquivalent: "")
    private let pauseMenu = NSMenu()
    private let reanchorItem = NSMenuItem(title: "Anchor This Display", action: #selector(reanchorNow), keyEquivalent: "")
    private var blurModeItems: [BlurMode: NSMenuItem] = [:]
    /// Items moving under the pointer mid-click would be worse than a menu a moment stale, so
    /// changes while it is open wait for it to close.
    private var isMenuOpen = false
    private var refreshWhenClosed = false
    private let blurModeItem = NSMenuItem(title: "Blur", action: nil, keyEquivalent: "")

    init(coordinator: AppCoordinator, windows: WindowController) {
        self.coordinator = coordinator
        self.windows = windows
        super.init()

        menu.delegate = self
        menu.autoenablesItems = false
        buildMenu()
        statusItem.menu = menu

        observeState()
        refresh()
    }

    private func buildMenu() {
        let menuFontSize = NSFont.menuFont(ofSize: 0).pointSize
        statusLabel.font = .systemFont(ofSize: menuFontSize, weight: .semibold)
        statusLabel.textColor = .labelColor
        statusLabel.maximumNumberOfLines = 0
        statusLabel.preferredMaxLayoutWidth = Self.detailWidth
        detailLabel.font = .menuFont(ofSize: menuFontSize)
        detailLabel.textColor = .labelColor
        detailLabel.maximumNumberOfLines = 0
        detailLabel.preferredMaxLayoutWidth = Self.detailWidth
        let stack = NSStackView(views: [statusLabel, detailLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)
        // One element for VoiceOver, so the line is read once, title then detail.
        stack.setAccessibilityElement(true)
        stack.setAccessibilityRole(.staticText)
        statusLabel.setAccessibilityElement(false)
        detailLabel.setAccessibilityElement(false)
        statusLineItem.view = stack
        menu.addItem(statusLineItem)
        menu.addItem(.separator())

        pauseMenu.addItem(action("For 1 Hour", #selector(pauseForAnHour)))
        pauseMenu.addItem(action("Until I Resume or Quit", #selector(pauseUntilResumed)))
        pauseItem.target = self
        menu.addItem(pauseItem)
        reanchorItem.target = self
        menu.addItem(reanchorItem)

        let blurMenu = NSMenu()
        for mode in BlurMode.allCases {
            let item = NSMenuItem(title: mode.menuTitle, action: #selector(selectBlurMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            blurModeItems[mode] = item
            blurMenu.addItem(item)
        }
        blurModeItem.submenu = blurMenu
        menu.addItem(blurModeItem)
        menu.addItem(.separator())

        // macOS 26 gives "Settings…" a gear and draws no custom menu images, so "Status…" gets none.
        menu.addItem(action("Status…", #selector(openStatus)))
        menu.addItem(action("Settings…", #selector(openSettings), key: ","))
        menu.addItem(action("About PrivacyPods", #selector(showAbout)))
        menu.addItem(action("PrivacyPods Help", #selector(showHelp)))
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit PrivacyPods", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // TCC sends no change notifications; opening the menu is a cheap moment to ask again.
        coordinator.refreshPermissions()
        refresh()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        if refreshWhenClosed {
            refreshWhenClosed = false
            refresh()
        }
    }

    private func observeState() {
        withObservationTracking {
            _ = coordinator.status
            _ = coordinator.issues
            _ = coordinator.coversView
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.isMenuOpen { self.refreshWhenClosed = true } else { self.refresh() }
                self.observeState()
            }
        }
    }

    /// During setup every step and unasked permission folds into Continue Setup…. Faults stay
    /// their own, and so does the Screen Recording item a blind cover points at.
    private var menuIssues: [Issue] {
        let settingUp = !coordinator.settings.settings.setupFinished
        return coordinator.issues.filter { issue in
            !(settingUp && issue.isSetupStep && !(issue == .permission(.screenRecording) && coordinator.hasShownBlindCover))
        }
    }

    private func refresh() {
        let status = coordinator.status
        let settings = coordinator.settings.settings

        statusLabel.stringValue = status.title
        let nextStep = status.nextStep(
            hotkey: coordinator.isReanchorHotkeyAvailable ? settings.reanchorHotkey.label : nil,
            canType: coordinator.canType
        )
        // A fault the status line does not mention (a failed lock once you are back) still gets its line.
        let faultLine = nextStep == nil ? menuIssues.lazy.compactMap(\.menuDetail).first : nil
        let detail = [status.effect, nextStep ?? faultLine].compactMap { $0 }.joined(separator: " ")
        detailLabel.stringValue = detail
        detailLabel.isHidden = detail.isEmpty
        statusLineItem.view?.setAccessibilityLabel(detail.isEmpty ? status.title : "\(status.title). \(detail)")
        rebuildTransientItems(status: status)
        fitStatusLine()

        // The state is in the title, so it can be read without opening the submenu.
        blurModeItem.title = "Blur: \(settings.blurMode.shortTitle)"
        if settings.isEnabled {
            pauseItem.title = "Pause"
            pauseItem.action = nil
            pauseItem.submenu = pauseMenu
        } else {
            pauseItem.submenu = nil
            pauseItem.title = "Resume"
            pauseItem.action = #selector(resume)
        }
        // With blur and lock both off there is nothing to pause.
        pauseItem.isEnabled = status != .protectionOff
        reanchorItem.isEnabled = coordinator.canReanchor
        reanchorItem.toolTip = coordinator.anchorUnavailableReason
        reanchorItem.keyEquivalent = coordinator.isReanchorHotkeyAvailable ? settings.reanchorHotkey.keyEquivalent ?? "" : ""
        reanchorItem.keyEquivalentModifierMask = settings.reanchorHotkey.modifiers.eventFlags
        for (mode, item) in blurModeItems {
            item.state = mode == settings.blurMode ? .on : .off
        }

        let issues = coordinator.issues
        let icon = StatusIcon(status: status, issues: issues, coversView: coordinator.coversView)
        let summary = status.summary.hasSuffix(".") ? status.summary : status.summary + "."
        let issueNote = issues.contains(where: \.badgesIcon) ? " Needs attention." : ""
        statusItem.button?.image = NSImage(systemSymbolName: icon.symbolName, accessibilityDescription: "PrivacyPods: \(summary)\(issueNote)")
        statusItem.button?.appearsDisabled = icon.isDimmed
    }

    /// A fixed wrap width: sizing to `menu.size` fed the menu's own padding back into the view, so
    /// the text crept to the right edge. Long setup items, the reason to go wider, fold into
    /// "Continue Setup…".
    private func fitStatusLine() {
        guard let view = statusLineItem.view else { return }
        // A fixed width, so the menu is at least as wide as the wrapped text plus both insets.
        view.frame.size = NSSize(width: Self.detailWidth + 32, height: view.fittingSize.height)
    }

    private func rebuildTransientItems(status: AppStatus) {
        transientItems.forEach(menu.removeItem)
        let settingUp = !coordinator.settings.settings.setupFinished
        let continueSetup = settingUp ? [action("Continue Setup…", #selector(openStatus))] : []
        let restart = coordinator.canRestartHeadTracking ? [action("Restart Head Tracking", #selector(restartHeadTracking))] : []
        transientItems =
            continueSetup + restart
            + menuIssues.map { issue in
                let item: NSMenuItem
                switch issue {
                case .permission:
                    item = action(issue.title, #selector(requestPermission(_:)))
                case .captureFailed:
                    item = action(issue.title, #selector(retryCapture))
                case .hotkeyTaken:
                    item = action(issue.title, #selector(openSettings))
                case .lockFailed, .lockUntested, .failModeUnchosen:
                    item = action(issue.title, #selector(openStatus))
                }
                item.representedObject = issue
                return item
            }
        if !transientItems.isEmpty { transientItems.append(.separator()) }
        for (offset, item) in transientItems.enumerated() {
            menu.insertItem(item, at: 2 + offset)
        }
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func pauseForAnHour() {
        coordinator.pause(for: 60 * 60)
    }

    @objc private func pauseUntilResumed() {
        coordinator.pause(for: nil)
    }

    @objc private func resume() {
        coordinator.resume()
    }

    @objc private func reanchorNow() {
        coordinator.reanchorAfterMenu()
    }

    @objc private func selectBlurMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? BlurMode else { return }
        coordinator.settings.settings.blurMode = mode
    }

    @objc private func openSettings() {
        windows.showSettings()
    }

    @objc private func requestPermission(_ sender: NSMenuItem) {
        guard case .permission(let permission) = sender.representedObject as? Issue else { return }
        windows.showStatus()
        coordinator.request(permission)
    }

    @objc private func restartHeadTracking() {
        coordinator.restartHeadTracking()
    }

    @objc private func retryCapture() {
        coordinator.retryCapture()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func showHelp() {
        NSWorkspace.shared.open(Self.helpURL)
    }

    private static let helpURL = URL(string: "https://github.com/wezzcoetzee/privacypods#supported-headphones")!

    @objc private func openStatus() {
        windows.showStatus()
    }

}
