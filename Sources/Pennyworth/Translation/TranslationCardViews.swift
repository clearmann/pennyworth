import AppKit
import Carbon

/// Color & visual tokens tuned for the clean Bob / Easydict-inspired translation card.
@MainActor enum TranslationPalette {
    static let panelCornerRadius: CGFloat = 13
    static let blockCornerRadius: CGFloat = 10

    static let panelBackground = dynamicColor(
        light: NSColor(calibratedWhite: 0.995, alpha: 0.985),
        dark: NSColor(calibratedRed: 0.118, green: 0.122, blue: 0.137, alpha: 0.97)
    )

    static let panelBorder = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.09),
        dark: NSColor.white.withAlphaComponent(0.12)
    )

    static let softBlockFill = dynamicColor(
        light: NSColor(calibratedRed: 0.953, green: 0.957, blue: 0.965, alpha: 1.0), // #F3F4F6
        dark: NSColor(calibratedRed: 0.165, green: 0.173, blue: 0.196, alpha: 1.0)   // #2A2C32
    )

    static let cardHeaderFill = dynamicColor(
        light: NSColor(calibratedRed: 0.929, green: 0.933, blue: 0.945, alpha: 1.0), // #EDEEF1
        dark: NSColor(calibratedRed: 0.196, green: 0.204, blue: 0.231, alpha: 1.0)   // #32343B
    )

    static let cardBodyFill = dynamicColor(
        light: NSColor(calibratedRed: 0.965, green: 0.969, blue: 0.976, alpha: 1.0), // #F6F7F9
        dark: NSColor(calibratedRed: 0.153, green: 0.161, blue: 0.184, alpha: 1.0)   // #27292F
    )

    static let detectedPillFill = dynamicColor(
        light: NSColor(calibratedRed: 0.902, green: 0.910, blue: 0.925, alpha: 1.0), // #E6E8EC
        dark: NSColor(calibratedRed: 0.227, green: 0.239, blue: 0.271, alpha: 1.0)
    )

    static let partOfSpeechText = dynamicColor(
        light: NSColor(calibratedRed: 0.486, green: 0.502, blue: 0.537, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.612, green: 0.631, blue: 0.675, alpha: 1.0)
    )

    static let hoverFill = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.06),
        dark: NSColor.white.withAlphaComponent(0.09)
    )

    private static func dynamicColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }
}

/// Clean opaque-white (Light) / charcoal (Dark) rounded root surface matching the reference card.
@MainActor final class TranslationRootSurfaceView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = TranslationPalette.panelCornerRadius
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = TranslationPalette.panelBackground.cgColor
            layer?.borderColor = TranslationPalette.panelBorder.cgColor
        }
    }
}

/// Soft borderless rounded block used for the source input box, language bar, and result cards.
@MainActor final class TranslationCardContainerView: NSView {
    enum Tone {
        case softBlock
        case resultCard
        case headerStrip
    }

    private let tone: Tone

    init(tone: Tone = .softBlock, cornerRadius: CGFloat? = nil) {
        self.tone = tone
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = cornerRadius ?? TranslationPalette.blockCornerRadius
        layer?.masksToBounds = true
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch tone {
            case .softBlock:
                layer?.backgroundColor = TranslationPalette.softBlockFill.cgColor
            case .resultCard:
                layer?.backgroundColor = TranslationPalette.cardBodyFill.cgColor
            case .headerStrip:
                layer?.backgroundColor = TranslationPalette.cardHeaderFill.cgColor
            }
        }
    }
}

/// Pill badge displaying "识别为 英语" with blue language emphasis inside the source card footer.
@MainActor final class DetectedLanguagePillView: NSView {
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 11
        isHidden = true

        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(detectedLanguage: TranslationLanguage?) {
        guard let detectedLanguage, detectedLanguage.isConcrete else {
            isHidden = true
            label.stringValue = ""
            return
        }
        isHidden = false
        let prefix = L10n.tr("translation.detected_prefix")
        let full = NSMutableAttributedString(
            string: prefix + " ",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        full.append(NSAttributedString(
            string: detectedLanguage.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: PennyworthTheme.accentPrimary,
            ]
        ))
        label.attributedStringValue = full
        applyAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = TranslationPalette.detectedPillFill.cgColor
        }
    }
}

/// Small tinted app-style badge icon for service card headers.
@MainActor final class TranslationBadgeIconView: NSView {
    private let imageView = NSImageView()
    private let badgeColor: NSColor

    init(symbolName: String, backgroundColor: NSColor, size: CGFloat = 20, pointSize: CGFloat = 11) {
        self.badgeColor = backgroundColor
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 5
        layer?.backgroundColor = backgroundColor.cgColor

        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        imageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        imageView.contentTintColor = .white
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(symbolName: String, backgroundColor: NSColor, pointSize: CGFloat = 11) {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        imageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        layer?.backgroundColor = backgroundColor.cgColor
    }
}

/// Compact hoverable SF Symbol icon button for the translation panel toolbar and cards.
@MainActor final class TranslationIconButton: NSButton {
    private var isHovered = false
    private var tracking: NSTrackingArea?
    private var defaultSymbolName: String
    private var activeSymbolName: String?
    private var isActiveState = false
    private let pointSize: CGFloat
    private let customTintColor: NSColor?

    init(
        symbolName: String,
        activeSymbolName: String? = nil,
        accessibilityLabel: String,
        toolTip: String? = nil,
        size: CGFloat = 26,
        pointSize: CGFloat = 13,
        tintColor: NSColor? = nil
    ) {
        self.defaultSymbolName = symbolName
        self.activeSymbolName = activeSymbolName
        self.pointSize = pointSize
        self.customTintColor = tintColor
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 6
        self.toolTip = toolTip ?? accessibilityLabel
        setAccessibilityLabel(accessibilityLabel)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
        ])
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setActive(_ active: Bool) {
        isActiveState = active
        refreshAppearance()
    }

    func setSymbol(_ symbolName: String) {
        defaultSymbolName = symbolName
        refreshAppearance()
    }

    func flashTemporarySymbol(_ symbolName: String, duration: TimeInterval = 1.2) {
        let original = defaultSymbolName
        defaultSymbolName = symbolName
        refreshAppearance(overrideColor: .systemGreen)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self else { return }
            self.defaultSymbolName = original
            self.refreshAppearance()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance(overrideColor: NSColor? = nil) {
        let name = isActiveState ? (activeSymbolName ?? defaultSymbolName) : defaultSymbolName
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        image = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityLabel())?
            .withSymbolConfiguration(config)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let overrideColor {
                contentTintColor = overrideColor
                layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.14).cgColor
                return
            }
            if isActiveState {
                contentTintColor = PennyworthTheme.accentPrimary
                layer?.backgroundColor = PennyworthTheme.selectionFill.cgColor
            } else if isHovered {
                contentTintColor = customTintColor ?? .labelColor
                layer?.backgroundColor = TranslationPalette.hoverFill.cgColor
            } else {
                contentTintColor = customTintColor ?? .secondaryLabelColor
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }
}

/// Editable source text view with IME-safe Return submission (`↵` translates, `⇧↵` inserts newline).
@MainActor final class TranslationSourceTextView: NSTextView {
    var placeholderText: String = "" {
        didSet { needsDisplay = true }
    }
    var onSubmit: (() -> Void)?
    var onEscape: (() -> Void)?
    var onTextEdited: ((String) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14.5),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 5
            let rect = NSRect(
                x: inset.width + padding,
                y: inset.height,
                width: max(0, bounds.width - (inset.width + padding) * 2),
                height: max(0, bounds.height - inset.height * 2)
            )
            (placeholderText as NSString).draw(in: rect, withAttributes: attrs)
        }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        onTextEdited?(string)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == UInt16(kVK_Escape), flags.isEmpty {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            onEscape?()
            return
        }

        if event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            if flags == .shift {
                insertNewlineIgnoringFieldEditor(nil)
                return
            }
            if flags.isEmpty || flags == .command {
                onSubmit?()
                return
            }
        }

        super.keyDown(with: event)
    }
}
