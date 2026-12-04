import AppKit

/// Non-interactive decorative chrome layer that never intercepts clicks or window drags.
@MainActor private final class PassthroughChromeView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Label that opts out of `NSVisualEffectView` vibrancy contrast boosting so
/// secondary/muted typography keeps its exact Light/Dark hierarchy.
@MainActor final class PanelSecondaryLabel: NSTextField {
    override var allowsVibrancy: Bool { false }

    convenience init(text: String = "") {
        self.init(labelWithString: text)
    }
}

/// Single-layer masked translucent panel surface with continuous squircle corners,
/// luminous light/dark glass tinting, and crisp 1px optical borders.
@MainActor final class FloatingPanelRootView: NSVisualEffectView {
    private let tintOverlay = PassthroughChromeView()
    private let innerHighlightOverlay = PassthroughChromeView()
    private let borderOverlay = PassthroughChromeView()
    private var innerHighlightConstraints: [NSLayoutConstraint] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = PennyworthTheme.panelCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        maskImage = Self.makeContinuousRoundedMaskImage(cornerRadius: PennyworthTheme.panelCornerRadius)

        configureChromeOverlays()
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearanceColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyAppearanceColors()
    }

    private func configureChromeOverlays() {
        [tintOverlay, innerHighlightOverlay, borderOverlay].forEach {
            $0.wantsLayer = true
            $0.translatesAutoresizingMaskIntoConstraints = false
            $0.layer?.cornerCurve = .continuous
            $0.layer?.masksToBounds = true
            addSubview($0)
        }
        // Keep tintOverlay at zPosition 0 (first subview) so it blends ON TOP OF
        // NSVisualEffectView's backdrop material while sitting underneath all content views.
        tintOverlay.layer?.zPosition = 0
        innerHighlightOverlay.layer?.zPosition = 999
        borderOverlay.layer?.zPosition = 1000

        let inset = currentPixelWidth()
        innerHighlightConstraints = [
            innerHighlightOverlay.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            innerHighlightOverlay.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            innerHighlightOverlay.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            innerHighlightOverlay.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ]

        NSLayoutConstraint.activate([
            tintOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            tintOverlay.topAnchor.constraint(equalTo: topAnchor),
            tintOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            borderOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            borderOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            borderOverlay.topAnchor.constraint(equalTo: topAnchor),
            borderOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ] + innerHighlightConstraints)
    }

    private func currentPixelWidth() -> CGFloat {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        return 1.0 / max(scale, 1.0)
    }

    private func applyAppearanceColors() {
        let pixel = currentPixelWidth()
        let radius = PennyworthTheme.panelCornerRadius
        tintOverlay.layer?.cornerRadius = radius
        borderOverlay.layer?.cornerRadius = radius
        borderOverlay.layer?.borderWidth = pixel
        innerHighlightOverlay.layer?.cornerRadius = max(radius - pixel, 0)
        innerHighlightOverlay.layer?.borderWidth = pixel

        if innerHighlightConstraints.count == 4 {
            innerHighlightConstraints[0].constant = pixel
            innerHighlightConstraints[1].constant = -pixel
            innerHighlightConstraints[2].constant = pixel
            innerHighlightConstraints[3].constant = -pixel
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            tintOverlay.layer?.backgroundColor = PennyworthTheme.panelGlassTint.cgColor
            borderOverlay.layer?.borderColor = PennyworthTheme.panelBorderOuter.cgColor
            innerHighlightOverlay.layer?.borderColor = PennyworthTheme.panelInnerHighlight.cgColor
        }
    }

    /// Generates a 9-slice stretchable black continuous-squircle mask so macOS clips both
    /// behind-window vibrancy and WindowServer shadows cleanly to the rounded panel silhouette.
    private static func makeContinuousRoundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let capInset = ceil(cornerRadius * 1.528) + 1
        let dimension = capInset * 2 + 2
        let size = NSSize(width: dimension, height: dimension)
        let image = NSImage(size: size, flipped: false) { rect in
            if let context = NSGraphicsContext.current?.cgContext {
                let maskLayer = CALayer()
                maskLayer.frame = rect
                maskLayer.backgroundColor = NSColor.black.cgColor
                maskLayer.cornerRadius = cornerRadius
                maskLayer.cornerCurve = .continuous
                maskLayer.masksToBounds = true
                maskLayer.render(in: context)
            } else {
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            }
            return true
        }
        image.capInsets = NSEdgeInsets(top: capInset, left: capInset, bottom: capInset, right: capInset)
        image.resizingMode = .stretch
        return image
    }
}

/// Borderless search field with appearance-adaptive subtle placeholder styling
/// while preserving `placeholderString` readback for accessibility and tests.
@MainActor final class PanelSearchTextField: NSTextField {
    private var storedPlaceholder: String?

    override var font: NSFont? {
        didSet { applyPlaceholderAppearance() }
    }

    override var placeholderString: String? {
        get { storedPlaceholder ?? super.placeholderString ?? placeholderAttributedString?.string }
        set {
            storedPlaceholder = newValue
            applyPlaceholderAppearance()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyPlaceholderAppearance()
    }

    func applyPlaceholderAppearance() {
        guard let text = storedPlaceholder else {
            placeholderAttributedString = nil
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            placeholderAttributedString = NSAttributedString(
                string: text,
                attributes: [
                    .font: font ?? PennyworthTheme.searchFont,
                    .foregroundColor: PennyworthTheme.searchPlaceholder,
                ]
            )
        }
    }
}

/// Shared layout helpers for floating launcher and clipboard panels.
@MainActor enum FloatingPanelChrome {
    static func configureResultsTable(
        _ tableView: NSTableView,
        in scrollView: NSScrollView,
        columnIdentifier: String,
        width: CGFloat,
        accessibilityLabel: String
    ) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(columnIdentifier))
        column.width = width
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = PennyworthTheme.rowHeight
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.style = .plain
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.setAccessibilityLabel(accessibilityLabel)
        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
    }
}

/// Subtle 1-physical-pixel divider aligned with the floating panel's hairline token.
@MainActor final class HairlineDividerView: NSView {
    private let vertical: Bool
    private var thicknessConstraint: NSLayoutConstraint!

    init(vertical: Bool = false) {
        self.vertical = vertical
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        let initialThickness = currentPixelWidth()
        thicknessConstraint = vertical
            ? widthAnchor.constraint(equalToConstant: initialThickness)
            : heightAnchor.constraint(equalToConstant: initialThickness)
        thicknessConstraint.isActive = true
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateThickness()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateThickness()
    }

    private func currentPixelWidth() -> CGFloat {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        return 1.0 / max(scale, 1.0)
    }

    private func updateThickness() {
        thicknessConstraint.constant = currentPixelWidth()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = PennyworthTheme.borderHairline.cgColor
        }
    }
}

/// Compact rounded pill used for mode tags, keyboard hints, and row action badges.
@MainActor final class KeycapBadgeView: NSView {
    enum Style {
        case neutral
        case accent
        case action
    }

    private let label = PanelSecondaryLabel(text: "")
    private var style: Style
    private var horizontalConstraints: [NSLayoutConstraint] = []
    private var verticalConstraints: [NSLayoutConstraint] = []
    var onTap: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { onTap == nil }

    init(text: String = "", style: Style = .neutral, monospaced: Bool = false) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = PennyworthTheme.badgeCornerRadius
        layer?.cornerCurve = .continuous
        label.stringValue = text
        label.font = monospaced ? PennyworthTheme.monoBadgeFont : PennyworthTheme.badgeFont
        label.lineBreakMode = .byTruncatingTail
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(label)

        let hInset: CGFloat = style == .neutral ? 5.5 : 7.5
        let vInset: CGFloat = style == .neutral ? 2 : 2.5
        horizontalConstraints = [
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: hInset),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -hInset),
        ]
        verticalConstraints = [
            label.topAnchor.constraint(equalTo: topAnchor, constant: vInset),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vInset),
        ]
        NSLayoutConstraint.activate(horizontalConstraints + verticalConstraints)

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
        isHidden = text.isEmpty
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(text: String, style: Style? = nil, accessibilityLabel: String? = nil) {
        label.stringValue = text
        if let style {
            self.style = style
            let hInset: CGFloat = style == .neutral ? 5.5 : 7.5
            let vInset: CGFloat = style == .neutral ? 2 : 2.5
            horizontalConstraints[0].constant = hInset
            horizontalConstraints[1].constant = -hInset
            verticalConstraints[0].constant = vInset
            verticalConstraints[1].constant = -vInset
        }
        if let accessibilityLabel { setAccessibilityLabel(accessibilityLabel) }
        isHidden = text.isEmpty
        applyAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearanceColors()
    }

    @objc private func handleClick() {
        onTap?()
    }

    private func applyAppearanceColors() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let pixel = 1.0 / max(scale, 1.0)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch style {
            case .neutral:
                layer?.backgroundColor = PennyworthTheme.keycapFill.cgColor
                layer?.borderWidth = pixel
                layer?.borderColor = PennyworthTheme.keycapBorder.cgColor
                label.textColor = PennyworthTheme.keycapText
            case .accent, .action:
                layer?.backgroundColor = PennyworthTheme.badgeAccentFill.cgColor
                layer?.borderWidth = 0
                layer?.borderColor = NSColor.clear.cgColor
                label.textColor = PennyworthTheme.badgeAccentText
            }
        }
    }
}
