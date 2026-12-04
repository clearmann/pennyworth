import AppKit

/// Subtle hover-responsive icon button for floating panel utility actions (e.g. Settings).
@MainActor final class PanelIconButton: NSView {
    private let iconView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var onTap: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    init(symbolName: String, pointSize: CGFloat = 14.5, size: CGFloat = 28) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous

        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
        setAccessibilityRole(.button)
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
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
        super.mouseEntered(with: event)
        isHovered = true
        applyAppearanceColors()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        applyAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    @objc private func handleClick() {
        onTap?()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isHovered
                ? PennyworthTheme.iconButtonHoverFill.cgColor
                : NSColor.clear.cgColor
            iconView.contentTintColor = isHovered
                ? .labelColor
                : PennyworthTheme.searchIconTint
        }
    }
}

/// Shared Spotlight-proportioned search header with leading symbol, borderless search input,
/// trailing mode badge or utility icon button, and a toggleable full-bleed hairline divider.
@MainActor final class SearchHeaderView: NSView {
    static let height: CGFloat = PennyworthTheme.headerHeight

    private let iconView = NSImageView()
    private let trailingStack = NSStackView()
    private let divider = HairlineDividerView()
    let badge = KeycapBadgeView(style: .accent, monospaced: false)
    let settingsButton = PanelIconButton(symbolName: "gearshape")

    var showsBottomDivider: Bool {
        get { !divider.isHidden }
        set { divider.isHidden = !newValue }
    }

    init(symbolName: String, searchField: NSTextField, showsSettingsButton: Bool = true) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17.5, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.font = PennyworthTheme.searchFont
        searchField.textColor = .labelColor
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        settingsButton.isHidden = !showsSettingsButton
        settingsButton.setAccessibilityLabel(L10n.tr("menu.settings"))
        settingsButton.toolTip = "\(L10n.tr("launcher.footer.settings")) (⌘,)"

        trailingStack.orientation = .horizontal
        trailingStack.alignment = .centerY
        trailingStack.spacing = 6
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingStack.addArrangedSubview(badge)
        trailingStack.addArrangedSubview(settingsButton)

        divider.isHidden = true

        [iconView, searchField, trailingStack, divider].forEach { addSubview($0) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),
            searchField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            searchField.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchField.trailingAnchor.constraint(equalTo: trailingStack.leadingAnchor, constant: -10),
            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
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
            iconView.contentTintColor = PennyworthTheme.searchIconTint
        }
    }
}

/// Compact clickable shortcut hint pair (e.g. `[⌘,] 设置`) for the expanded footer bar.
@MainActor private final class FooterHintButton: NSView {
    private let keycap: KeycapBadgeView
    private let titleLabel = PanelSecondaryLabel(text: "")
    var onTap: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    init(keycapText: String, title: String) {
        keycap = KeycapBadgeView(text: keycapText, style: .neutral, monospaced: true)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = title
        titleLabel.font = PennyworthTheme.statusFont
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [keycap, titleLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
        keycap.onTap = { [weak self] in self?.onTap?() }
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    @objc private func handleClick() {
        onTap?()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            titleLabel.textColor = PennyworthTheme.rowSubtitle
        }
    }
}

/// Shared slim bottom footer displaying the status message and subtle keyboard hints.
@MainActor final class StatusFooterView: NSView {
    static let height: CGFloat = PennyworthTheme.footerHeight

    private let divider = HairlineDividerView()
    private let statusLabel: NSTextField
    private let settingsHint: FooterHintButton
    private let escapeBadge = KeycapBadgeView(text: "Esc", style: .neutral, monospaced: true)
    private let hintsStack = NSStackView()
    private var heightConstraint: NSLayoutConstraint!

    var onSettingsTap: (() -> Void)? {
        didSet { settingsHint.onTap = onSettingsTap }
    }

    var onDismissTap: (() -> Void)? {
        didSet { escapeBadge.onTap = onDismissTap }
    }

    var showsTopDivider: Bool {
        get { !divider.isHidden }
        set { divider.isHidden = !newValue }
    }

    init(statusLabel: NSTextField, showsSettingsHint: Bool = true) {
        self.statusLabel = statusLabel
        self.settingsHint = FooterHintButton(keycapText: "⌘,", title: L10n.tr("launcher.footer.settings"))
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = PennyworthTheme.statusFont
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        settingsHint.isHidden = !showsSettingsHint
        hintsStack.orientation = .horizontal
        hintsStack.alignment = .centerY
        hintsStack.spacing = 8
        hintsStack.translatesAutoresizingMaskIntoConstraints = false
        hintsStack.setContentHuggingPriority(.required, for: .horizontal)
        hintsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        hintsStack.addArrangedSubview(settingsHint)
        hintsStack.addArrangedSubview(escapeBadge)

        [divider, statusLabel, hintsStack].forEach { addSubview($0) }
        heightConstraint = heightAnchor.constraint(equalToConstant: Self.height)

        NSLayoutConstraint.activate([
            heightConstraint,
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: hintsStack.leadingAnchor, constant: -10),
            hintsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            hintsStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setCollapsed(_ collapsed: Bool) {
        isHidden = collapsed
        heightConstraint.constant = collapsed ? 0 : Self.height
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = PennyworthTheme.footerTint.cgColor
            statusLabel.textColor = PennyworthTheme.rowSubtitle
        }
    }
}

/// Clean macOS Spotlight-styled result cell shared by the launcher and clipboard history panels.
@MainActor final class ResultCellView: NSTableCellView {
    private let cardBackground = NSView()
    private let iconContainer = NSView()
    private let subtitle = PanelSecondaryLabel(text: "")
    private let textStack = NSStackView()
    private let actionBadge = KeycapBadgeView(style: .action, monospaced: false)
    private var isRowSelected = false
    private var usesSymbolSlot = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        cardBackground.wantsLayer = true
        cardBackground.layer?.cornerRadius = PennyworthTheme.cardCornerRadius
        cardBackground.layer?.cornerCurve = .continuous
        cardBackground.layer?.borderWidth = 0

        iconContainer.wantsLayer = true
        iconContainer.layer?.cornerRadius = PennyworthTheme.iconCornerRadius
        iconContainer.layer?.cornerCurve = .continuous

        let image = NSImageView()
        image.imageScaling = .scaleProportionallyDown

        let title = NSTextField(labelWithString: "")
        title.font = PennyworthTheme.rowTitleFont
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitle.font = PennyworthTheme.rowSubtitleFont
        subtitle.lineBreakMode = .byTruncatingMiddle
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1.5
        textStack.addArrangedSubview(title)
        textStack.addArrangedSubview(subtitle)

        [cardBackground, iconContainer, textStack, actionBadge].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        image.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(image)

        NSLayoutConstraint.activate([
            cardBackground.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            cardBackground.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            cardBackground.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            cardBackground.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            iconContainer.leadingAnchor.constraint(equalTo: cardBackground.leadingAnchor, constant: 10),
            iconContainer.centerYAnchor.constraint(equalTo: cardBackground.centerYAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 30),
            iconContainer.heightAnchor.constraint(equalToConstant: 30),
            image.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 28),
            image.heightAnchor.constraint(equalToConstant: 28),
            textStack.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: 11),
            textStack.centerYAnchor.constraint(equalTo: cardBackground.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: actionBadge.leadingAnchor, constant: -10),
            actionBadge.trailingAnchor.constraint(equalTo: cardBackground.trailingAnchor, constant: -10),
            actionBadge.centerYAnchor.constraint(equalTo: cardBackground.centerYAnchor),
        ])

        imageView = image
        textField = title
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    func configure(_ result: SearchResult, icon: NSImage?, selected: Bool,
                   usesSymbolBackground: Bool = false, actionBadgeText: String? = nil) {
        isRowSelected = selected
        usesSymbolSlot = usesSymbolBackground
        textField?.stringValue = result.title
        subtitle.stringValue = result.subtitle
        subtitle.isHidden = result.subtitle.isEmpty
        imageView?.image = icon
        imageView?.symbolConfiguration = usesSymbolBackground
            ? NSImage.SymbolConfiguration(pointSize: 15.5, weight: .medium)
            : nil
        let badgeText = actionBadgeText ?? PennyworthTheme.actionKeycapTitle(for: result.action)
        actionBadge.update(text: selected ? badgeText : "", style: .action)
        setAccessibilityLabel(result.subtitle.isEmpty ? result.title : "\(result.title)，\(result.subtitle)")
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cardBackground.layer?.backgroundColor = isRowSelected
                ? PennyworthTheme.selectionFill.cgColor
                : NSColor.clear.cgColor
            iconContainer.layer?.backgroundColor = usesSymbolSlot
                ? PennyworthTheme.surfaceElevated.cgColor
                : NSColor.clear.cgColor
            subtitle.textColor = PennyworthTheme.rowSubtitle
            imageView?.contentTintColor = usesSymbolSlot
                ? (isRowSelected ? PennyworthTheme.accentPrimary : PennyworthTheme.searchIconTint)
                : nil
        }
    }
}
