import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum DefaultsKey {
        static let keyCode = "hotKeyKeyCode"
        static let modifiers = "hotKeyModifiers"
        static let display = "hotKeyDisplay"
    }

    private let store = ClipboardStore()
    private var watcher: PasteboardWatcher!
    private var panel: PanelController!
    private var hotKey: HotKey!
    private var statusItem: NSStatusItem!
    private var settingsWindow: SettingsWindowController?
    private var hotKeyMenuItem: NSMenuItem?
    private var accessibilityMenuItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?

    /// Приложение, в которое вернём фокус и вставим текст.
    private var previousApp: NSRunningApplication?
    /// Последнее чужое активное приложение — на случай, если панель
    /// открыли из меню-бара, когда frontmost уже мы сами.
    private var lastExternalApp: NSRunningApplication?

    private var binding: HotKeyBinding = .default
    private var trustedAtLaunch = false
    private var lastKnownTrust = false
    private var didRequestAccessibilityFromPaste = false
    private var trustTimer: Timer?

    private var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    private var autoPasteState: AutoPasteState {
        isAccessibilityTrusted ? .enabled : .disabled
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        trustedAtLaunch = isAccessibilityTrusted
        lastKnownTrust = trustedAtLaunch
        Log.write("launch: trusted=\(trustedAtLaunch) bundle=\(Bundle.main.bundleIdentifier ?? "?")")

        watcher = PasteboardWatcher()
        watcher.onChange = { [weak self] change in
            guard let self else { return }

            if Preferences.isPaused {
                Log.write("skip: запись на паузе")
                return
            }
            // Источник копирования — последнее чужое активное приложение:
            // на момент проверки frontmost может быть уже наша панель.
            let source = lastExternalApp
            if Preferences.isIgnored(source?.bundleIdentifier) {
                Log.write("skip: \(source?.localizedName ?? "?") в исключениях")
                return
            }

            switch change {
            case .text(let text):
                Log.write("clipboard: текст, \(text.count) символов")
                self.store.addText(text)
            case .image(let data, let width, let height):
                Log.write("clipboard: картинка \(width)×\(height)")
                self.store.addImage(data, width: width, height: height)
            case .files(let urls):
                Log.write("clipboard: файлы (\(urls.count))")
                self.store.addFiles(urls)
            }
        }
        watcher.start()

        panel = PanelController(store: store)
        panel.onPaste = { [weak self] entry in
            self?.paste(entry)
        }
        panel.onHide = { [weak self] in
            self?.restoreFocusAfterDismiss()
        }
        panel.onFooterAction = { [weak self] in
            self?.panel.hideWithoutCallback()
            self?.requestAccessibility()
        }

        hotKey = HotKey { [weak self] in
            self?.togglePanel()
        }

        binding = loadBinding()
        apply(binding, persist: false)

        setupStatusItem()
        startTrackingFrontmostApp()
        startTrustMonitor()

        let environment = ProcessInfo.processInfo.environment
        if environment["BUFFER_SHOW_ON_LAUNCH"] == "1" || environment["BUFFER_OPEN_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if environment["BUFFER_OPEN_SETTINGS"] == "1" {
                    self?.openSettings()
                } else {
                    self?.openPanel()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.write("terminate")
    }

    // MARK: - Хоткей

    private func loadBinding() -> HotKeyBinding {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: DefaultsKey.keyCode) != nil else {
            return .default
        }
        return HotKeyBinding(
            keyCode: UInt32(defaults.integer(forKey: DefaultsKey.keyCode)),
            carbonModifiers: UInt32(defaults.integer(forKey: DefaultsKey.modifiers)),
            display: defaults.string(forKey: DefaultsKey.display) ?? "…"
        )
    }

    private func apply(_ newBinding: HotKeyBinding, persist: Bool) {
        binding = newBinding
        let registered = hotKey.register(
            keyCode: newBinding.keyCode,
            modifiers: newBinding.carbonModifiers
        )
        Log.write("hotkey: \(newBinding.display) registered=\(registered)")
        hotKeyMenuItem?.title = "История буфера  \(newBinding.display)"
        settingsWindow?.update(binding: newBinding)

        if persist {
            let defaults = UserDefaults.standard
            defaults.set(Int(newBinding.keyCode), forKey: DefaultsKey.keyCode)
            defaults.set(Int(newBinding.carbonModifiers), forKey: DefaultsKey.modifiers)
            defaults.set(newBinding.display, forKey: DefaultsKey.display)
        }

        if !registered && persist {
            showBusyAlert(for: newBinding)
        }
    }

    private func showBusyAlert(for newBinding: HotKeyBinding) {
        let alert = NSAlert()
        alert.messageText = "Сочетание занято"
        alert.informativeText = "\(newBinding.display) не удалось зарегистрировать — его уже использует другая программа. Выбери другое."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Панель и вставка

    private func togglePanel() {
        if panel.isVisible {
            panel.hide()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        if let frontmost, frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = frontmost
        } else if let last = lastExternalApp, !last.isTerminated {
            previousApp = last
        }
        Log.write(
            "openPanel: frontmost=\(frontmost?.localizedName ?? "nil") "
            + "target=\(previousApp?.localizedName ?? "nil") trusted=\(isAccessibilityTrusted)"
        )
        panel.setAutoPasteState(autoPasteState)
        panel.show()
    }

    private func restoreFocusAfterDismiss() {
        if settingsWindow?.window?.isVisible == true { return }
        previousApp?.activate()
        previousApp = nil
    }

    private func writeToPasteboard(_ entry: ClipEntry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch entry.content {
        case .text(let text):
            pasteboard.setString(text, forType: .string)

        case .image(let image):
            let url = store.imagesDirectory.appendingPathComponent(image.fileName)
            guard let data = try? Data(contentsOf: url) else {
                Log.write("paste: файл изображения не найден (\(image.fileName))")
                return
            }
            pasteboard.setData(data, forType: .png)
            if let rep = NSBitmapImageRep(data: data),
               let tiff = rep.representation(using: .tiff, properties: [:]) {
                pasteboard.setData(tiff, forType: .tiff)
            }

        case .files(let paths):
            let urls = paths.map { URL(fileURLWithPath: $0) as NSURL }
            pasteboard.writeObjects(urls)
        }
    }

    private func paste(_ entry: ClipEntry) {
        let target = previousApp
        previousApp = nil

        writeToPasteboard(entry)
        watcher.syncChangeCount()
        store.promote(entry.id)

        panel.hideWithoutCallback()

        Log.write(
            "paste: \(entry.title.prefix(40).debugDescription), target=\(target?.localizedName ?? "nil"), "
            + "trusted=\(isAccessibilityTrusted)"
        )

        guard let target, !target.isTerminated else {
            Log.write("paste: нет целевого приложения — только буфер")
            return
        }

        guard isAccessibilityTrusted else {
            target.activate()
            if !didRequestAccessibilityFromPaste {
                didRequestAccessibilityFromPaste = true
                Log.write("paste: нет разрешения — открываю настройки")
                requestAccessibility()
            }
            return
        }

        if target.isActive {
            Log.write("paste: target уже активен")
            postCommandV(after: 0.06)
        } else {
            pasteWhenActive(target)
        }
    }

    /// Ждём, пока вернётся фокус, и только тогда жмём ⌘V — иначе вставка
    /// уйдёт в панель или в предыдущее окно.
    private func pasteWhenActive(_ target: NSRunningApplication, attempt: Int = 0) {
        if target.isActive {
            Log.write("paste: target активен на попытке \(attempt)")
            postCommandV(after: 0.06)
            return
        }
        guard attempt < 25 else {
            Log.write("paste: не дождались активации \(target.localizedName ?? "?")")
            return
        }
        if attempt == 0 {
            target.activate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            self?.pasteWhenActive(target, attempt: attempt + 1)
        }
    }

    private func postCommandV(after delay: TimeInterval) {        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            Log.write("paste: отправляю ⌘V")
            Self.sendCommandV()
        }
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key: CGKeyCode = 9 // kVK_ANSI_V
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: - Автовставка (Универсальный доступ)

    private func requestAccessibility() {
        Log.write("accessibility: запрос разрешения")
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        // Если системный запрос не показался (например, уже отказывали) —
        // открываем нужную панель настроек напрямую.
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if !AXIsProcessTrusted() {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func startTrustMonitor() {
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let trusted = AXIsProcessTrusted()
            guard trusted != self.lastKnownTrust else { return }
            self.lastKnownTrust = trusted
            Log.write("accessibility: стало \(trusted ? "granted" : "denied")")
            if self.panel.isVisible {
                self.panel.setAutoPasteState(self.autoPasteState)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trustTimer = timer
    }

    // MARK: - Активное приложение

    private func startTrackingFrontmostApp() {
        lastExternalApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    @objc private func appDidActivate(_ notification: Notification) {
        guard
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.bundleIdentifier != Bundle.main.bundleIdentifier,
            !app.isTerminated
        else { return }
        lastExternalApp = app
    }

    // MARK: - Меню-бар

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = makeMenuBarIcon()

        let menu = NSMenu()
        menu.delegate = self

        let open = NSMenuItem(title: "", action: #selector(openFromMenu), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        hotKeyMenuItem = open

        menu.addItem(.separator())

        let pause = NSMenuItem(title: "Приостановить запись", action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)
        pauseMenuItem = pause

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Настройки…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)

        let accessibility = NSMenuItem(
            title: "Разрешить автовставку…",
            action: #selector(accessibilityFromMenu),
            keyEquivalent: ""
        )
        accessibility.target = self
        menu.addItem(accessibility)
        accessibilityMenuItem = accessibility

        let clear = NSMenuItem(title: "Очистить историю", action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)

        menu.addItem(.separator())

        let log = NSMenuItem(title: "Открыть лог", action: #selector(openLog), keyEquivalent: "")
        log.target = self
        menu.addItem(log)

        let restart = NSMenuItem(title: "Перезапустить", action: #selector(relaunch), keyEquivalent: "")
        restart.target = self
        menu.addItem(restart)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        statusItem.menu = menu
        open.title = "История буфера  \(binding.display)"
    }

    private func makeMenuBarIcon() -> NSImage? {
        if let image = NSImage(named: "MenuBarIcon") {
            image.isTemplate = true
            image.size = NSSize(width: 18, height: 18)
            Log.write("menubar: свой глиф 18×18")
            return image
        }

        Log.write("menubar: глиф не найден, беру SF Symbol")
        let symbol = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Buffer")
        symbol?.isTemplate = true
        return symbol
    }

    func menuWillOpen(_ menu: NSMenu) {
        hotKeyMenuItem?.title = "История буфера  \(binding.display)"
        pauseMenuItem?.state = Preferences.isPaused ? .on : .off
        let trusted = isAccessibilityTrusted
        accessibilityMenuItem?.title = trusted ? "Автовставка включена" : "Разрешить автовставку…"
        accessibilityMenuItem?.isEnabled = !trusted
    }

    @objc private func togglePause() {
        Preferences.isPaused = !Preferences.isPaused
        Log.write("pause: \(Preferences.isPaused)")
    }

    @objc private func openFromMenu() {
        openPanel()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let controller = SettingsWindowController(binding: binding)
            controller.onCapture = { [weak self] newBinding in
                self?.apply(newBinding, persist: true)
            }
            // Пока идёт запись, глобальный хоткей снимаем: иначе Carbon
            // перехватит нажатие раньше, чем оно дойдёт до поля.
            controller.onRecordingChanged = { [weak self] recording in
                guard let self else { return }
                if recording {
                    self.hotKey.unregister()
                } else {
                    self.hotKey.register(
                        keyCode: self.binding.keyCode,
                        modifiers: self.binding.carbonModifiers
                    )
                }
            }
            controller.onLimitChanged = { [weak self] limit in
                self?.store.setLimit(limit)
            }
            controller.onClearHistory = { [weak self] in
                self?.store.clear()
            }
            settingsWindow = controller
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func accessibilityFromMenu() {
        requestAccessibility()
    }

    @objc private func clearHistory() {
        store.clear()
    }

    @objc private func openLog() {
        try? FileManager.default.createDirectory(
            at: Log.fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if !FileManager.default.fileExists(atPath: Log.fileURL.path) {
            FileManager.default.createFile(atPath: Log.fileURL.path, contents: Data())
        }
        NSWorkspace.shared.activateFileViewerSelecting([Log.fileURL])
    }

    @objc private func relaunch() {
        Log.write("relaunch")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.7; /usr/bin/open -n '\(Bundle.main.bundlePath)'"]
        try? process.run()
        NSApp.terminate(nil)
    }
}
