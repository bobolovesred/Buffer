import AppKit
import ServiceManagement
import UniformTypeIdentifiers

final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onCapture: ((HotKeyBinding) -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?
    var onLimitChanged: ((Int) -> Void)?
    var onClearHistory: (() -> Void)?

    private let recorder = HotKeyRecorderView()
    private let limitPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let launchSwitch = NSSwitch()
    private let appsTable = NSTableView()
    private let appsScroll = NSScrollView()
    private let removeAppButton = NSButton(title: "Удалить", target: nil, action: nil)

    private var ignoredApps: [String] = Preferences.ignoredBundleIDs
    private let limitOptions = [50, 100, 200, 500, 1000]

    init(binding: HotKeyBinding) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 430),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Настройки Buffer"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        buildContent(binding: binding)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) не поддерживается")
    }

    func update(binding: HotKeyBinding) {
        recorder.display = binding.display
    }

    func windowWillClose(_ notification: Notification) {
        recorder.stopRecording()
    }

    // MARK: - UI

    private func buildContent(binding: HotKeyBinding) {
        guard let content = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false

        // Хоткей
        root.addArrangedSubview(sectionLabel("ХОТКЕЙ"))
        recorder.display = binding.display
        recorder.onCapture = { [weak self] newBinding in
            self?.onCapture?(newBinding)
        }
        recorder.onRecordingChanged = { [weak self] recording in
            self?.onRecordingChanged?(recording)
        }
        recorder.translatesAutoresizingMaskIntoConstraints = false
        recorder.widthAnchor.constraint(equalToConstant: 170).isActive = true
        recorder.heightAnchor.constraint(equalToConstant: 28).isActive = true
        root.addArrangedSubview(recorder)

        let hotkeyHint = NSTextField(wrappingLabelWithString: "Кликни по полю и нажми сочетание. Esc — отмена.")
        hotkeyHint.font = .systemFont(ofSize: 10.5)
        hotkeyHint.textColor = .tertiaryLabelColor
        root.addArrangedSubview(hotkeyHint)

        root.addArrangedSubview(separator())

        // История
        root.addArrangedSubview(sectionLabel("ИСТОРИЯ"))

        limitPopup.addItems(withTitles: limitOptions.map { "\($0) записей" })
        let current = Preferences.historyLimit
        let closest = limitOptions.enumerated().min {
            abs($0.element - current) < abs($1.element - current)
        }?.offset ?? 2
        limitPopup.selectItem(at: closest)
        limitPopup.target = self
        limitPopup.action = #selector(limitChanged)

        let limitRow = NSStackView(views: [fieldLabel("Хранить:"), limitPopup])
        limitRow.orientation = .horizontal
        limitRow.spacing = 10
        root.addArrangedSubview(limitRow)

        launchSwitch.target = self
        launchSwitch.action = #selector(toggleLaunchAtLogin)
        launchSwitch.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let launchRow = NSStackView(views: [fieldLabel("Запускать при входе:"), launchSwitch])
        launchRow.orientation = .horizontal
        launchRow.spacing = 10
        root.addArrangedSubview(launchRow)

        root.addArrangedSubview(separator())

        // Исключения
        root.addArrangedSubview(sectionLabel("НЕ ЗАПОМИНАТЬ ИЗ ПРИЛОЖЕНИЙ"))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        column.resizingMask = .autoresizingMask
        appsTable.addTableColumn(column)
        appsTable.headerView = nil
        appsTable.rowHeight = 22
        appsTable.style = .inset
        appsTable.dataSource = self
        appsTable.delegate = self
        appsTable.selectionHighlightStyle = .regular

        appsScroll.documentView = appsTable
        appsScroll.hasVerticalScroller = true
        appsScroll.borderType = .bezelBorder
        appsScroll.translatesAutoresizingMaskIntoConstraints = false
        root.addArrangedSubview(appsScroll)
        appsScroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        appsScroll.heightAnchor.constraint(equalToConstant: 110).isActive = true

        let addButton = NSButton(title: "Добавить…", target: self, action: #selector(addIgnoredApp))
        addButton.bezelStyle = .rounded
        removeAppButton.target = self
        removeAppButton.action = #selector(removeIgnoredApp)
        removeAppButton.bezelStyle = .rounded
        removeAppButton.isEnabled = false

        let appButtons = NSStackView(views: [addButton, removeAppButton])
        appButtons.orientation = .horizontal
        appButtons.spacing = 8
        root.addArrangedSubview(appButtons)

        let appsHint = NSTextField(wrappingLabelWithString: "Копии из этих приложений не попадут в историю.")
        appsHint.font = .systemFont(ofSize: 10.5)
        appsHint.textColor = .tertiaryLabelColor
        root.addArrangedSubview(appsHint)

        root.addArrangedSubview(separator())

        let clearButton = NSButton(title: "Очистить историю", target: self, action: #selector(clearHistory))
        clearButton.bezelStyle = .rounded
        root.addArrangedSubview(clearButton)

        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            root.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -18),
        ])

        content.layoutSubtreeIfNeeded()
        let height = root.fittingSize.height + 36
        window?.setContentSize(NSSize(width: 480, height: height))
    }

    private func sectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func fieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        return label
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 440).isActive = true
        return box
    }

    // MARK: - Действия

    @objc private func limitChanged() {
        let index = limitPopup.indexOfSelectedItem
        guard limitOptions.indices.contains(index) else { return }
        let value = limitOptions[index]
        Log.write("settings: лимит истории \(value)")
        onLimitChanged?(value)
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if launchSwitch.state == .on {
                try service.register()
            } else {
                try service.unregister()
            }
            Log.write("login item: \(launchSwitch.state == .on ? "on" : "off"), status=\(service.status.rawValue)")

            if launchSwitch.state == .on && service.status == .requiresApproval {
                let alert = NSAlert()
                alert.messageText = "Нужно подтверждение"
                alert.informativeText = "Разреши Buffer в System Settings → General → Login Items."
                alert.runModal()
            }
        } catch {
            launchSwitch.state = launchSwitch.state == .on ? .off : .on
            Log.write("login item: ошибка \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = "Не удалось изменить автозапуск"
            alert.informativeText = """
            \(error.localizedDescription)

            Можно включить вручную: System Settings → General → Login Items.
            """
            alert.runModal()
        }
    }

    @objc private func addIgnoredApp() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Добавить"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            for url in panel.urls {
                guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
                if !self.ignoredApps.contains(bundleID) {
                    self.ignoredApps.append(bundleID)
                }
            }
            Preferences.ignoredBundleIDs = self.ignoredApps
            self.appsTable.reloadData()
            Log.write("settings: исключения \(self.ignoredApps)")
        }
    }

    @objc private func removeIgnoredApp() {
        let row = appsTable.selectedRow
        guard ignoredApps.indices.contains(row) else { return }
        ignoredApps.remove(at: row)
        Preferences.ignoredBundleIDs = ignoredApps
        appsTable.reloadData()
        removeAppButton.isEnabled = false
        Log.write("settings: исключения \(ignoredApps)")
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Очистить историю?"
        alert.informativeText = "Все записи, включая закреплённые, будут удалены."
        alert.addButton(withTitle: "Очистить")
        alert.addButton(withTitle: "Отмена")
        if alert.runModal() == .alertFirstButtonReturn {
            onClearHistory?()
        }
    }

    // MARK: - Таблица исключений

    func numberOfRows(in tableView: NSTableView) -> Int {
        ignoredApps.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("appcell")
        let cell: NSTableCellView

        if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }

        cell.textField?.stringValue = displayName(for: ignoredApps[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        removeAppButton.isEnabled = appsTable.selectedRow >= 0
    }

    private func displayName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let bundle = Bundle(url: url) else { return bundleID }
        return bundle.infoDictionary?["CFBundleName"] as? String
            ?? url.deletingPathExtension().lastPathComponent
    }
}
