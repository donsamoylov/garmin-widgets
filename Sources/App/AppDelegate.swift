import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = AppState()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var signInWindow: NSWindow?
    private var dashboardWindow: NSWindow?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Garmin Widgets")
        item.button?.target = self
        item.button?.action = #selector(toggle)

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: Dashboard(
            state: state,
            signIn: { [weak self] in self?.showSignIn() },
            quit: { NSApp.terminate(nil) }))

        state.onSignedIn = { [weak self] in
            // Окно входа закрываем совсем: страница Garmin с введенными данными не должна оставаться в памяти.
            self?.signInWindow?.close()
            self?.signInWindow = nil
        }
        NSApp.mainMenu = Self.menu()
        LoginItem.install()
        Updater.shared.start()

        // Раз в полчаса и после сна: Garmin пересчитывает показатели после синхронизации часов.
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.state.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(20))
                await self?.state.refresh()
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.donsamoylov.garminwidgets.open"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.open() }
        }
        Task { await state.refresh() }
        // Без входа показывать нечего: окно входа открываем сразу, не заставляя искать значок.
        if !state.signedIn { showSignIn() }
    }

    /// Клик по виджету и повторный запуск из Finder приходят сюда.
    func application(_ application: NSApplication, open urls: [URL]) { open() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        open()
        return false
    }

    /// У приложения без значка в Dock меню не видно, но без него в полях не работают Cmd+V и Cmd+C.
    private static func menu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        appItem.submenu?.addItem(withTitle: "Quit Garmin Widgets", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }

    /// Открыть приложение «как обычное»: без входа — окно входа, со входом — панель.
    private func open() {
        if state.signedIn {
            showDashboard()
        } else {
            showSignIn()
        }
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        state.reload()
        if state.stale { Task { await state.refresh() } }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Панель обычным окном: значок в меню может быть скрыт за вырезом экрана, и поповер от него уезжает за край.
    private func showDashboard() {
        popover.performClose(nil)
        state.reload()
        if state.stale { Task { await state.refresh() } }
        if dashboardWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: Dashboard(
                state: state,
                signIn: { [weak self] in self?.showSignIn() },
                quit: { NSApp.terminate(nil) })))
            window.title = "Garmin Widgets"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            dashboardWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        dashboardWindow?.makeKeyAndOrderFront(nil)
    }

    private func showSignIn() {
        popover.performClose(nil)
        if signInWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: WebSignInView(state: state)))
            window.title = "Sign in to Garmin Connect"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            signInWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        signInWindow?.makeKeyAndOrderFront(nil)
    }
}
