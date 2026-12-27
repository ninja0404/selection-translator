import SwiftUI

@main
@MainActor
final class Huayi: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = Huayi()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    private let prefs = Preferences()
    private lazy var controller = Coordinator(prefs)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var settings: NSWindow?
    private var overlay: NSPanel?
    private var sourceApp: NSRunningApplication?
    private var refreshAccess: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        status.button?.setAccessibilityLabel("划译")
        prefs.onEdit = { [weak self] in
            self?.controller.settingsChanged()
            self?.updateIcon()
        }
        updateIcon()
        installAppMenu()
        controller.start()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(workspaceChanged), name: name, object: nil)
        }
        if !UserDefaults.standard.bool(forKey: "seenSetup") || !prefs.trusted || !prefs.ready {
            openSettings()
            UserDefaults.standard.set(true, forKey: "seenSetup")
        }
    }

    private func installAppMenu() {
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "设置与试读…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "退出划译", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let edit = NSMenu(title: "编辑")
        for (label, selector, key) in [("剪切", "cut:", "x"), ("拷贝", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        overlay?.orderOut(nil)
        overlay = nil
        if notification.name == NSWorkspace.didActivateApplicationNotification, NSEvent.pressedMouseButtons & 1 != 0 {
            controller.applicationActivated(pressedAt: Coordinator.mouseLocation)
            return
        }
        controller.cancel()
        prefs.refresh()
        updateIcon()
    }

    private func updateIcon() {
        let symbol = prefs.enabled ? "character.bubble" : "pause.circle"
        status.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "划译")
        status.button?.toolTip = "划译 · \(prefs.status)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        prefs.refresh()
        sourceApp = NSWorkspace.shared.frontmostApplication
        menu.removeAllItems()
        func command(_ title: String, _ symbol: String, _ action: Selector, key: String = "") {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = self
        }
        menu.addItem(.sectionHeader(title: prefs.status))
        command(prefs.enabled ? "暂停划译" : "继续划译", prefs.enabled ? "pause.circle" : "play.circle", #selector(toggle))
        if prefs.engine == .local && prefs.ocr && prefs.enabled && prefs.installed {
            command("框选翻译…", "text.viewfinder", #selector(pickRegion))
        }
        menu.addItem(.separator())
        command("设置与试读…", "gearshape", #selector(openSettings), key: ",")
        let quit = menu.addItem(withTitle: "退出划译", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
    }

    @objc private func toggle() { prefs.enabled.toggle() }

    @objc private func pickRegion() {
        guard let app = sourceApp, let id = app.bundleIdentifier,
              prefs.permits(id, manual: true), let screen = status.button?.window?.screen ?? NSScreen.main else {
            prefs.notice = "此应用不允许识别"
            openSettings()
            return
        }
        controller.cancel()
        overlay = RegionPicker.begin(on: screen) { [weak self] area in
            guard let self else { return }
            overlay?.orderOut(nil)
            overlay = nil
            if let area { controller.recognize(pid: app.processIdentifier, area: area) }
        }
    }

    @objc private func openSettings() {
        prefs.refresh()
        if settings == nil {
            let view = NSHostingView(rootView: Settings(prefs: prefs, controller: controller))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "划译"
            window.backgroundColor = .settingsCanvas
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = false
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.center()
            NotificationCenter.default.addObserver(self, selector: #selector(didCloseSettings), name: NSWindow.willCloseNotification, object: window)
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
        refreshAccess?.cancel()
        refreshAccess = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, settings?.isVisible == true else { return }
                if prefs.refreshAccess() { updateIcon() }
            }
        }
    }

    @objc private func didCloseSettings() {
        refreshAccess?.cancel()
        controller.cancel()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        refreshAccess?.cancel()
        controller.stop()
        Task {
            await controller.engine.unload()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }
}
