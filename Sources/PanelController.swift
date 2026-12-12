import AppKit

final class ClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum AutoPasteState {
    case enabled
    case disabled
}

/// Панель истории: поиск, список, клавиатура, Enter — сразу вставка.
final class PanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate, NSMenuDelegate {
    var onPaste: ((ClipEntry) -> Void)?
    var onHide: (() -> Void)?
    var onFooterAction: (() -> Void)?

    private let store: ClipboardStore
    private let panel: ClipPanel
    private let background = PanelBackgroundView()
    private let searchContainer = RoundedBackgroundView()
    private let searchIcon = NSImageView()
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scrollView = FadingScrollView()
    private let emptyIcon = NSImageView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footerSeparator = NSBox()
    private let hintsLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let clearButton = NSButton(title: "Очистить всё", target: nil, action: nil)
    private let footerButton = NSButton(title: "", target: nil, action: nil)

    private var filtered: [ClipEntry] = []
    private var query = ""
    private var keyMonitor: Any?
    private var clearConfirmTimer: Timer?
    private var isConfirmingClearAll = false

    var isVisible: Bool { panel.isVisible }

    init(store: ClipboardStore) {
        self.store = store
        self.panel = ClipPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        configurePanel()
        configureContent()

        store.onChange = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.applyFilter()
        }
    }

    func show() {
        searchField.stringValue = ""
        applyFilter()
        positionPanel()
        installKeyMonitor()

        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        Log.write("panel show: entries=\(filtered.count)")
    }

    /// Скрыть по Esc/клику мимо — с возвратом фокуса прошлому приложению.
    func hide() {
        guard panel.isVisible else { return }
        cancelClearConfirmation()
        removeKeyMonitor()
        panel.orderOut(nil)
        panel.alphaValue = 1
        Log.write("panel hide")
        onHide?()
    }

    /// Скрыть перед вставкой — без колбэка, чтобы не перебить адресата.
    func hideWithoutCallback() {
        guard panel.isVisible else { return }
        cancelClearConfirmation()
        removeKeyMonitor()
        panel.orderOut(nil)
        panel.alphaValue = 1
        Log.write("panel hide (paste)")
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    /// Показываем в подвале, сработает ли Enter «сразу» или нужен ⌘V.
    func setAutoPasteState(_ state: AutoPasteState) {
        switch state {
        case .enabled:
            footerButton.isHidden = true
            hintsLabel.isHidden = false
            countLabel.isHidden = false
            hintsLabel.attributedStringValue = Self.hintsText()
        case .disabled:
            footerButton.isHidden = false
            hintsLabel.isHidden = true
            countLabel.isHidden = true
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.linkColor,
            ]
            footerButton.attributedTitle = NSAttributedString(
                string: "Автовставка выключена: после Enter нужен ⌘V · Разрешить",
                attributes: attributes
            )
        }
    }

    // MARK: - Настройка

    private func configurePanel() {
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .none

        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.cornerRadius = 16
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.layer?.masksToBounds = true
        panel.contentView = background
    }

    private func configureContent() {
        searchContainer.cornerRadius = 9
        searchContainer.color = .labelColor
        searchContainer.colorAlpha = 0.07
        searchContainer.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = "Поиск в истории"
        searchField.delegate = self
        searchField.font = .systemFont(ofSize: 14)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.translatesAutoresizingMaskIntoConstraints = false
        // Своя лупа: штатная при borderless-поле наезжает на текст.
        (searchField.cell as? NSSearchFieldCell)?.searchButtonCell = nil

        let magnifier = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        magnifier?.isTemplate = true
        searchIcon.image = magnifier
        searchIcon.contentTintColor = .tertiaryLabelColor
        searchIcon.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 54
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.style = .plain
        tableView.selectionHighlightStyle = .regular
        tableView.allowsEmptySelection = true
        tableView.focusRingType = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(handleClick)

        let contextMenu = NSMenu()
        contextMenu.delegate = self
        tableView.menu = contextMenu

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let iconConfig = NSImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        emptyIcon.image = NSImage(systemSymbolName: "tray", accessibilityDescription: nil)?
            .withSymbolConfiguration(iconConfig)
        emptyIcon.contentTintColor = .tertiaryLabelColor
        emptyIcon.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        footerSeparator.boxType = .separator
        footerSeparator.translatesAutoresizingMaskIntoConstraints = false

        hintsLabel.font = .systemFont(ofSize: 11)
        hintsLabel.textColor = .tertiaryLabelColor
        hintsLabel.attributedStringValue = Self.hintsText()
        hintsLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .tertiaryLabelColor
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        clearButton.isBordered = false
        clearButton.target = self
        clearButton.action = #selector(clearAllTapped)
        clearButton.attributedTitle = NSAttributedString(
            string: "Очистить всё",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        clearButton.toolTip = "Удалить всю историю, включая закреплённые записи"
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        footerButton.isBordered = false
        footerButton.alignment = .left
        footerButton.target = self
        footerButton.action = #selector(footerTapped)
        footerButton.isHidden = true
        footerButton.translatesAutoresizingMaskIntoConstraints = false

        searchContainer.addSubview(searchIcon)
        searchContainer.addSubview(searchField)
        background.addSubview(searchContainer)
        background.addSubview(scrollView)
        background.addSubview(emptyIcon)
        background.addSubview(emptyLabel)
        background.addSubview(footerSeparator)
        background.addSubview(hintsLabel)
        background.addSubview(countLabel)
        background.addSubview(clearButton)
        background.addSubview(footerButton)

        NSLayoutConstraint.activate([
            searchContainer.topAnchor.constraint(equalTo: background.topAnchor, constant: 12),
            searchContainer.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            searchContainer.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            searchContainer.heightAnchor.constraint(equalToConstant: 36),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: searchContainer.trailingAnchor, constant: -8),
            searchField.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),

            searchIcon.leadingAnchor.constraint(equalTo: searchContainer.leadingAnchor, constant: 11),
            searchIcon.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 13),
            searchIcon.heightAnchor.constraint(equalToConstant: 13),

            scrollView.topAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -6),

            footerSeparator.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 6),
            footerSeparator.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 12),
            footerSeparator.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            footerSeparator.heightAnchor.constraint(equalToConstant: 1),

            hintsLabel.topAnchor.constraint(equalTo: footerSeparator.bottomAnchor, constant: 9),
            hintsLabel.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 14),
            hintsLabel.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -11),

            countLabel.centerYAnchor.constraint(equalTo: hintsLabel.centerYAnchor),
            countLabel.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -12),

            clearButton.centerYAnchor.constraint(equalTo: hintsLabel.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -14),
            clearButton.heightAnchor.constraint(equalToConstant: 20),

            footerButton.centerYAnchor.constraint(equalTo: hintsLabel.centerYAnchor),
            footerButton.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 14),
            footerButton.trailingAnchor.constraint(lessThanOrEqualTo: clearButton.leadingAnchor, constant: -8),

            emptyIcon.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            emptyIcon.centerYAnchor.constraint(equalTo: background.centerYAnchor, constant: -18),

            emptyLabel.topAnchor.constraint(equalTo: emptyIcon.bottomAnchor, constant: 8),
            emptyLabel.centerXAnchor.constraint(equalTo: background.centerXAnchor),
        ])
    }

    private static func hintsText() -> NSAttributedString {
        let parts: [(String, String)] = [
            ("↵", "вставить"),
            ("⌘P", "закрепить"),
            ("⌘⌫", "удалить"),
        ]
        let result = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(
                    string: "   ·   ",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11),
                        .foregroundColor: NSColor.quaternaryLabelColor,
                    ]
                ))
            }
            result.append(NSAttributedString(
                string: part.0,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            ))
            result.append(NSAttributedString(
                string: " " + part.1,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.tertiaryLabelColor,
                ]
            ))
        }
        return result
    }

    private func positionPanel() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let x = (visible.midX - size.width / 2).rounded()
        let y = (visible.maxY - size.height - 120).rounded()
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Данные

    private func applyFilter(selecting target: UUID? = nil) {
        query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let needle = query.lowercased()

        filtered = needle.isEmpty
            ? store.entries
            : store.entries.filter { $0.searchText.contains(needle) }

        tableView.reloadData()

        let isEmpty = filtered.isEmpty
        emptyLabel.isHidden = !isEmpty
        emptyIcon.isHidden = !isEmpty
        if isEmpty {
            emptyLabel.stringValue = needle.isEmpty ? "Пока пусто — скопируй что-нибудь" : "Ничего не найдено"
            emptyIcon.image = NSImage(
                systemSymbolName: needle.isEmpty ? "tray" : "magnifyingglass",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 26, weight: .regular))
        }

        countLabel.stringValue = Self.countText(store.entries.count)
        let historyEmpty = store.entries.isEmpty
        clearButton.isEnabled = !historyEmpty
        clearButton.alphaValue = historyEmpty ? 0.45 : 1

        if let target, let index = filtered.firstIndex(where: { $0.id == target }) {
            select(row: index)
        } else if !filtered.isEmpty {
            select(row: 0)
        } else {
            tableView.deselectAll(nil)
        }
    }

    private static func countText(_ count: Int) -> String {
        let mod100 = count % 100
        let mod10 = count % 10
        let word: String
        if mod100 >= 11 && mod100 <= 14 {
            word = "записей"
        } else if mod10 == 1 {
            word = "запись"
        } else if mod10 >= 2 && mod10 <= 4 {
            word = "записи"
        } else {
            word = "записей"
        }
        return "\(count) \(word)"
    }

    private func select(row: Int) {
        guard !filtered.isEmpty else { return }
        let clamped = min(max(row, 0), filtered.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: clamped), byExtendingSelection: false)
        tableView.scrollRowToVisible(clamped)
    }

    private func commitSelection() {
        let row = tableView.selectedRow
        guard filtered.indices.contains(row) else {
            Log.write("commit: нет выбранной строки (row=\(row), всего=\(filtered.count))")
            return
        }
        Log.write("commit: row=\(row) превью=\(filtered[row].title.prefix(40).debugDescription)")
        onPaste?(filtered[row])
    }

    @objc private func handleClick() {
        cancelClearConfirmation()
        let row = tableView.clickedRow
        Log.write("mouse click: row=\(row)")
        guard row >= 0 else { return }
        select(row: row)
        commitSelection()
    }

    private func togglePin(row: Int) {
        cancelClearConfirmation()
        guard filtered.indices.contains(row) else { return }
        let id = filtered[row].id
        store.togglePin(id)
        applyFilter(selecting: id)
    }

    private func delete(row: Int) {
        cancelClearConfirmation()
        guard filtered.indices.contains(row) else { return }
        let entry = filtered[row]
        Log.write("delete: \(entry.title.prefix(30).debugDescription)")
        store.remove(entry.id)
        applyFilter()
    }

    /// Двухшаговая очистка вместо модального алерта: панель — nonactivating,
    /// обычное окно в ней не получает клавиатуру. Первый клик «взводит» кнопку,
    /// второй — очищает; Esc или повторное открытие панели снимают взвод.
    private func toggleClearAll() {
        guard !store.entries.isEmpty else { return }
        if isConfirmingClearAll {
            cancelClearConfirmation()
            Log.write("clear all: \(store.entries.count) записей")
            store.clear()
            return
        }

        isConfirmingClearAll = true
        clearButton.attributedTitle = NSAttributedString(
            string: "Точно очистить?",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.systemRed,
            ]
        )
        clearButton.toolTip = "Нажми ещё раз, чтобы удалить всю историю"
        clearConfirmTimer?.invalidate()
        clearConfirmTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            self?.cancelClearConfirmation()
        }
    }

    private func cancelClearConfirmation() {
        clearConfirmTimer?.invalidate()
        clearConfirmTimer = nil
        guard isConfirmingClearAll else { return }
        isConfirmingClearAll = false
        clearButton.attributedTitle = NSAttributedString(
            string: "Очистить всё",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        clearButton.toolTip = "Удалить всю историю, включая закреплённые записи"
    }

    // MARK: - Контекстное меню

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard filtered.indices.contains(row) else { return }
        let entry = filtered[row]

        let pinItem = NSMenuItem(
            title: entry.pinned ? "Открепить" : "Закрепить",
            action: #selector(contextTogglePin(_:)),
            keyEquivalent: ""
        )
        pinItem.target = self
        pinItem.tag = row
        menu.addItem(pinItem)

        let deleteItem = NSMenuItem(
            title: "Удалить",
            action: #selector(contextDelete(_:)),
            keyEquivalent: ""
        )
        deleteItem.target = self
        deleteItem.tag = row
        menu.addItem(deleteItem)
    }

    @objc private func contextTogglePin(_ sender: NSMenuItem) {
        togglePin(row: sender.tag)
    }

    @objc private func contextDelete(_ sender: NSMenuItem) {
        delete(row: sender.tag)
    }

    @objc private func clearAllTapped() {
        toggleClearAll()
    }

    @objc private func footerTapped() {
        Log.write("footer tapped")
        onFooterAction?()
    }

    // MARK: - Клавиатура

    /// Ловим Enter/Esc/стрелки на уровне приложения, а не через делегат
    /// поискового поля — так работает независимо от field editor.
    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.command) {
                switch event.keyCode {
                case 35: // P
                    Log.write("key: cmd-p")
                    self.togglePin(row: self.tableView.selectedRow)
                    return nil
                case 51: // Delete
                    if flags.contains(.shift) {
                        Log.write("key: cmd-shift-delete")
                        self.toggleClearAll()
                    } else {
                        Log.write("key: cmd-delete")
                        self.delete(row: self.tableView.selectedRow)
                    }
                    return nil
                default:
                    break
                }
            }

            if self.isConfirmingClearAll {
                if event.keyCode == 53 { // Escape отменяет очистку, панель не закрываем
                    Log.write("key: escape (clear cancelled)")
                    self.cancelClearConfirmation()
                    return nil
                }
                self.cancelClearConfirmation()
            }

            switch event.keyCode {
            case 36, 76: // Return, keypad Enter
                Log.write("key: return")
                self.commitSelection()
                return nil
            case 53: // Escape
                Log.write("key: escape")
                self.hide()
                return nil
            case 125: // Down
                self.select(row: self.tableView.selectedRow + 1)
                return nil
            case 126: // Up
                self.select(row: self.tableView.selectedRow - 1)
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int {
        filtered.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ClipRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("cell")
        let cell: ClipCellView

        if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? ClipCellView {
            cell = reused
        } else {
            cell = ClipCellView()
            cell.identifier = identifier
        }

        cell.configure(entry: filtered[row], query: query, imagesDirectory: store.imagesDirectory)
        return cell
    }

    // MARK: - Поиск

    func controlTextDidChange(_ obj: Notification) {
        cancelClearConfirmation()
        applyFilter()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            select(row: tableView.selectedRow - 1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            select(row: tableView.selectedRow + 1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            commitSelection()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
            return true
        default:
            return false
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}
