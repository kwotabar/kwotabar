import AppKit
import SwiftUI
import KwotabarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, AppCommands {
    private let settings = AppSettings()
    private let notifier = Notifier()
    private lazy var controller = UsageController(settings: settings)
    private lazy var codex = CodexController(settings: settings, usage: controller)
    private lazy var status = StatusChecker(settings: settings)
    private lazy var updates = UpdateChecker(settings: settings)
    private let settingsNavigation = SettingsNavigation()
    private var welcomeWindow: NSWindow?
    private var statusItem: StatusItemController?
    private var notch: NotchController?
    private var signInWindow: SignInWindowController?
    private var dashboardWindow: NSWindow?
    private let detailsFocus = DetailsFocus()
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Opened from the disk image: offer to move to Applications first.
        if MoveToApplications.offerIfNeeded() { return }
        // Opened from Applications: the install disk image has done its job.
        MoveToApplications.ejectInstallDiskImage()
        buildMainMenu()
        notifier.onClick = { [weak self] _ in self?.statusItem?.showPopover() }
        notifier.requestAuthorizationIfNeeded()
        controller.notifier = notifier
        controller.codex = codex
        status.notifier = notifier
        statusItem = StatusItemController(controller: controller, codex: codex, settings: settings, status: status,
                                          updates: updates, commands: self)
        notch = NotchController(controller: controller, codex: codex, settings: settings) { [weak self] in self?.statusItem?.showPopover() }
        notch?.rebuild()
        controller.start()
        codex.start()
        status.start()
        updates.start()
        if !settings.welcomeCompleted { openWelcome() }
        // For checking the look: `open -a Kwotabar --args --show-dropdown` opens the dropdown by itself.
        if CommandLine.arguments.contains("--show-dropdown") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.statusItem?.showPopover() }
        }
    }

    func openWelcome() {
        closePopovers()
        settingsWindow?.close()
        if welcomeWindow == nil {
            let firstTime = !settings.welcomeCompleted
            let view = WelcomeView(settings: settings, controller: controller, codex: codex, commands: self,
                                   hasNotchDisplay: NotchController.notchScreen != nil) { [weak self] in
                self?.welcomeWindow?.close()
            }
            let host = NSHostingController(rootView: view)
            host.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: host)
            w.title = "Welcome to Kwotabar"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            welcomeWindow = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Closing the window counts as done, so it doesn't come back at every launch.
                    self?.settings.welcomeCompleted = true
                    self?.welcomeWindow = nil
                    // The first time, show where Kwotabar lives: there's no Dock icon to find it by.
                    if firstTime {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.statusItem?.showPopover(withHint: true) }
                    }
                }
            }
        }
        NSApp.activate()
        welcomeWindow?.makeKeyAndOrderFront(nil)
        // At launch macOS may not let a menu bar app come forward, so make sure the welcome isn't hidden behind other windows.
        welcomeWindow?.orderFrontRegardless()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening Kwotabar again (from Applications, Spotlight or the Dock) while it's running
    /// opens the dropdown, so you can see where it lives. The welcome window comes forward instead while it's open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        log.notice("opened again")
        if let welcomeWindow, welcomeWindow.isVisible {
            welcomeWindow.makeKeyAndOrderFront(nil)
        } else {
            statusItem?.showPopover()
        }
        return false
    }

    // MARK: AppCommands

    private func closePopovers() {
        statusItem?.closePopover()
    }

    func openSignIn() {
        closePopovers()
        if let w = signInWindow { w.show(); return }
        let w = SignInWindowController { [weak self] in self?.controller.didSignIn() }
        w.onClose = { [weak self] in
            guard let self else { return }
            signInWindow = nil
            // If the window was closed by hand, check once whether the sign-in went through.
            if controller.status == .signedOut { controller.refresh(.signIn) }
        }
        signInWindow = w
        w.show()
    }

    func openDetails(_ service: Service?) {
        closePopovers()
        if dashboardWindow == nil {
            let host = NSHostingController(rootView: DashboardView(controller: controller, codex: codex, settings: settings,
                                                                   commands: self, focus: detailsFocus))
            let w = NSWindow(contentViewController: host)
            w.title = "Kwotabar Details"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 960, height: 820))
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("KwotabarDashboard")
            if w.frame.origin == .zero { w.center() }
            dashboardWindow = w
        }
        NSApp.activate()
        dashboardWindow?.makeKeyAndOrderFront(nil)
        if let service { detailsFocus.show(service) }
    }

    @objc private func openAbout() { showSettings(page: .about) }

    @objc func openSettings() { showSettings(page: nil) }

    func showSettings(page: SettingsPage?) {
        closePopovers()
        if let page { settingsNavigation.page = page }
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, controller: controller, codex: codex, notifier: notifier,
                                    updates: updates, navigation: settingsNavigation, commands: self,
                                    hasNotchDisplay: NotchController.notchScreen != nil)
            let host = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: host)
            w.title = "Kwotabar Settings"
            w.styleMask = [.titled, .closable, .resizable]
            w.setContentSize(NSSize(width: 760, height: 580))
            w.contentMinSize = NSSize(width: 700, height: 460)
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func openUsagePage() {
        closePopovers()
        NSWorkspace.shared.open(Links.usagePage)
    }

    func openCodexUsagePage() {
        closePopovers()
        NSWorkspace.shared.open(Links.codexUsagePage)
    }

    /// Opens the ChatGPT app (where Codex lives), or the Codex page if the app isn't there.
    func openChatGPT() {
        closePopovers()
        let ids = ["com.openai.codex", "com.openai.chat"]
        if let app = ids.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(Links.codexUsagePage)
        }
    }

    func refreshNow() {
        controller.refresh(.manual)
        codex.refresh(.manual)
    }

    @objc func quit() { NSApp.terminate(nil) }

    @objc private func showDashboardFromMenu() { openDetails(nil) }

    // MARK: Menu (needed for ⌘C / ⌘V in the sign-in window, ⌘W and ⌘Q)

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Kwotabar")
        appMenu.addItem(withTitle: "About Kwotabar", action: #selector(openAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Details", action: #selector(showDashboardFromMenu), keyEquivalent: "d").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Kwotabar", action: #selector(quit), keyEquivalent: "q").target = self
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }
}
