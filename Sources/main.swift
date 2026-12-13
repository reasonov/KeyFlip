import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let preferences = Preferences()
    private var status: NSStatusItem!
    private var settings: NSWindow?
    private var accessTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureEditMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        preferences.accessChanged = { [weak self] granted in self?.displayAccess(granted) }
        displayAccess(preferences.trusted)
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        preferences.enableLoginOnInstall()
        if !preferences.shortcutError.isEmpty || !preferences.loginError.isEmpty ||
            !UserDefaults.standard.bool(forKey: "opened") {
            showSettings()
        }
        UserDefaults.standard.set(true, forKey: "opened")
    }

    private func displayAccess(_ granted: Bool) {
        let symbol = granted ? "character.cursor.ibeam" : "lock.trianglebadge.exclamationmark"
        let label = granted ? "KeyFlip" : "KeyFlip — требуется доступ к другим приложениям"
        status.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            ?? NSImage(systemSymbolName: granted ? "keyboard" : "lock", accessibilityDescription: label)
        status.button?.toolTip = label
        accessTimer?.invalidate()
        accessTimer = nil
        if !granted {
            accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.preferences.refreshAccess()
            }
        }
    }

    private func configureEditMenu() {
        let menu = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "Завершить KeyFlip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "KeyFlip", action: nil, keyEquivalent: "").submenu = application
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Скопировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выделить всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(withTitle: "Правка", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        preferences.refresh()
        menu.removeAllItems()
        menu.addItem(withTitle: "KeyFlip    \(preferences.title)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let enabled = menu.addItem(withTitle: "Включено", action: #selector(toggle), keyEquivalent: "")
        enabled.target = self
        enabled.state = preferences.enabled ? .on : .off
        if !preferences.trusted {
            let item = menu.addItem(withTitle: "Разрешить доступ…", action: #selector(access), keyEquivalent: "")
            item.target = self
        }
        let item = menu.addItem(withTitle: "Настройки…", action: #selector(showSettings), keyEquivalent: ",")
        item.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Завершить KeyFlip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func access() { preferences.openAccess() }
    @objc private func toggle() { preferences.enabled.toggle() }

    @objc private func showSettings() {
        preferences.refresh()
        if settings == nil {
            let controller = NSHostingController(rootView: SettingsView(preferences: preferences))
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.title = "Настройки KeyFlip"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { preferences.refresh() }
    func windowDidResignKey(_ notification: Notification) { preferences.cancelRecording() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { preferences.terminate() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
