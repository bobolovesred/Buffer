import AppKit

enum ThumbnailCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func thumbnail(named name: String, in directory: URL) -> NSImage? {
        if let cached = cache.object(forKey: name as NSString) {
            return cached
        }
        let url = directory.appendingPathComponent(name)
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }
}

/// Фон панели: материал + внутренняя обводка и блик сверху.
final class PanelBackgroundView: NSVisualEffectView {
    var cornerRadius: CGFloat = 16

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let bounds = self.bounds
        let stroke = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: cornerRadius - 0.5,
            yRadius: cornerRadius - 0.5
        )
        NSColor.separatorColor.withAlphaComponent(0.65).setStroke()
        stroke.lineWidth = 1
        stroke.stroke()

        // Тонкий блик по верхней кромке — как у системных поповеров.
        NSColor.white.withAlphaComponent(0.07).setFill()
        NSRect(
            x: cornerRadius,
            y: bounds.height - 1,
            width: max(0, bounds.width - cornerRadius * 2),
            height: 1
        ).fill()
    }
}

/// Скруглённая подложка (например, под поле поиска).
final class RoundedBackgroundView: NSView {
    var cornerRadius: CGFloat = 9
    var color: NSColor = .labelColor { didSet { needsDisplay = true } }
    var colorAlpha: CGFloat = 0.07 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        color.withAlphaComponent(colorAlpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
    }
}

/// Список с растворяющейся нижней кромкой — чтобы строки не обрывались в подвал.
final class FadingScrollView: NSScrollView {
    private let fade = CAGradientLayer()

    override func layout() {
        super.layout()
        wantsLayer = true
        fade.frame = bounds
        fade.colors = [
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor,
        ]
        fade.locations = [0, 0.90, 1]
        layer?.mask = fade
    }
}

/// Строка списка: иконка/превью, текст, вторая строка с деталями и метка «закреплено».
final class ClipCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private let subtitleField = NSTextField(labelWithString: "")
    private let pinView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) не поддерживается")
    }

    private func setup() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 7
        iconView.layer?.masksToBounds = true

        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.font = .systemFont(ofSize: 13)
        titleField.textColor = .labelColor
        textField = titleField

        subtitleField.translatesAutoresizingMaskIntoConstraints = false
        subtitleField.lineBreakMode = .byTruncatingTail
        subtitleField.maximumNumberOfLines = 1
        subtitleField.font = .systemFont(ofSize: 11)
        subtitleField.textColor = .secondaryLabelColor

        let pin = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Закреплено")
        pin?.isTemplate = true
        pinView.image = pin
        pinView.contentTintColor = .tertiaryLabelColor
        pinView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleField)
        addSubview(subtitleField)
        addSubview(pinView)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 34),
            iconView.heightAnchor.constraint(equalToConstant: 34),

            pinView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            pinView.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinView.widthAnchor.constraint(equalToConstant: 12),
            pinView.heightAnchor.constraint(equalToConstant: 12),

            titleField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            titleField.trailingAnchor.constraint(equalTo: pinView.leadingAnchor, constant: -10),
            titleField.topAnchor.constraint(equalTo: topAnchor, constant: 10),

            subtitleField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            subtitleField.trailingAnchor.constraint(equalTo: titleField.trailingAnchor),
            subtitleField.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 2),
            subtitleField.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -9),
        ])
    }

    func configure(entry: ClipEntry, query: String, imagesDirectory: URL) {
        if let thumbName = entry.imageThumbName,
           let thumb = ThumbnailCache.thumbnail(named: thumbName, in: imagesDirectory) {
            iconView.image = thumb
            iconView.contentTintColor = nil
            iconView.layer?.borderWidth = 1
            iconView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        } else {
            let symbol = NSImage(systemSymbolName: entry.kindSymbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .regular))
            symbol?.isTemplate = true
            iconView.image = symbol
            iconView.contentTintColor = .secondaryLabelColor
            iconView.layer?.borderWidth = 0
        }

        titleField.attributedStringValue = entry.attributedTitle(query: query)
        subtitleField.stringValue = entry.subtitle
        pinView.isHidden = !entry.pinned
    }
}

/// Строка: мягкая плашка при наведении и акцентная при выборе.
final class ClipRowView: NSTableRowView {
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { needsDisplay = true }
    }

    private var pillRect: NSRect {
        bounds.insetBy(dx: 6, dy: 2)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isHovered, !isSelected else { return }
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7).fill()
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}
