import AppKit

/// Centralized visual tokens and presentation rules for Pennyworth's native AppKit surfaces.
@MainActor enum PennyworthTheme {
    // MARK: - Geometry & Radii

    static let panelCornerRadius: CGFloat = 16
    static let cardCornerRadius: CGFloat = 9
    static let iconCornerRadius: CGFloat = 7
    static let badgeCornerRadius: CGFloat = 5.5

    static let headerHeight: CGFloat = 56
    static let footerHeight: CGFloat = 32
    static let listVerticalPadding: CGFloat = 12
    static let rowHeight: CGFloat = 50

    /// Pure single-row Spotlight capsule height when idle with no query or results.
    static let collapsedPanelHeight: CGFloat = headerHeight
    /// Compact header + single divider + status footer height when showing a message with zero rows.
    static let statusOnlyPanelHeight: CGFloat = headerHeight + footerHeight
    /// Chrome height surrounding visible result rows (header + list vertical padding + footer).
    static let expandedChromeHeight: CGFloat = headerHeight + listVerticalPadding + footerHeight

    // MARK: - Typography

    static let searchFont = NSFont.systemFont(ofSize: 19, weight: .regular)
    static let rowTitleFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    static let rowSubtitleFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    static let statusFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    static let badgeFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let monoBadgeFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)

    // MARK: - Dynamic Colors (Light / Dark)

    static let accentPrimary = dynamicColor(
        light: NSColor(calibratedRed: 0.184, green: 0.435, blue: 0.929, alpha: 1.0), // #2F6FED
        dark: NSColor(calibratedRed: 0.357, green: 0.553, blue: 0.937, alpha: 1.0)   // #5B8DEF
    )

    static let panelGlassTint = dynamicColor(
        light: NSColor.white.withAlphaComponent(0.58),
        dark: NSColor(calibratedRed: 0.086, green: 0.094, blue: 0.118, alpha: 0.58)
    )

    static let panelBorderOuter = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.11),
        dark: NSColor.white.withAlphaComponent(0.15)
    )

    static let panelInnerHighlight = dynamicColor(
        light: NSColor.white.withAlphaComponent(0.78),
        dark: NSColor.white.withAlphaComponent(0.10)
    )

    static let badgeAccentText = dynamicColor(
        light: NSColor(calibratedRed: 0.165, green: 0.408, blue: 0.890, alpha: 1.0), // #2A68E3
        dark: NSColor(calibratedRed: 0.478, green: 0.655, blue: 1.000, alpha: 1.0)   // #7AA7FF
    )

    static let searchPlaceholder = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.36),
        dark: NSColor.white.withAlphaComponent(0.36)
    )

    static let searchIconTint = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.45),
        dark: NSColor.white.withAlphaComponent(0.50)
    )

    static let rowSubtitle = dynamicColor(
        light: NSColor(calibratedRed: 0.43, green: 0.45, blue: 0.49, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.58, green: 0.61, blue: 0.66, alpha: 1.0)
    )

    static let footerTint = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.022),
        dark: NSColor.white.withAlphaComponent(0.032)
    )

    static let keycapFill = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.055),
        dark: NSColor.white.withAlphaComponent(0.095)
    )

    static let keycapBorder = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.09),
        dark: NSColor.white.withAlphaComponent(0.12)
    )

    static let keycapText = dynamicColor(
        light: NSColor(calibratedRed: 0.38, green: 0.40, blue: 0.44, alpha: 1.0),
        dark: NSColor(calibratedRed: 0.68, green: 0.71, blue: 0.76, alpha: 1.0)
    )

    static let iconButtonHoverFill = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.06),
        dark: NSColor.white.withAlphaComponent(0.10)
    )

    static let surfaceCard = dynamicColor(
        light: NSColor.white.withAlphaComponent(0.72),
        dark: NSColor(calibratedRed: 0.125, green: 0.145, blue: 0.180, alpha: 0.68)
    )

    static let surfaceElevated = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.05),
        dark: NSColor.white.withAlphaComponent(0.085)
    )

    static let selectionFill = dynamicColor(
        light: NSColor(calibratedRed: 0.184, green: 0.435, blue: 0.929, alpha: 0.12),
        dark: NSColor(calibratedRed: 0.357, green: 0.553, blue: 0.937, alpha: 0.22)
    )

    static let selectionBorder = dynamicColor(
        light: NSColor(calibratedRed: 0.184, green: 0.435, blue: 0.929, alpha: 0.24),
        dark: NSColor(calibratedRed: 0.357, green: 0.553, blue: 0.937, alpha: 0.36)
    )

    static let borderHairline = dynamicColor(
        light: NSColor.black.withAlphaComponent(0.075),
        dark: NSColor.white.withAlphaComponent(0.095)
    )

    static let badgeAccentFill = dynamicColor(
        light: NSColor(calibratedRed: 0.184, green: 0.435, blue: 0.929, alpha: 0.12),
        dark: NSColor(calibratedRed: 0.357, green: 0.553, blue: 0.937, alpha: 0.22)
    )

    // MARK: - Row Action Labeling

    /// Maps a search action to the compact action hint shown on the highlighted row.
    static func actionKeycapTitle(for action: SearchAction) -> String {
        switch action {
        case .openApplication, .openFile, .openURL:
            return L10n.tr("launcher.keycap.open")
        case .revealFile:
            return L10n.tr("launcher.keycap.reveal")
        case .copyText:
            return L10n.tr("launcher.keycap.copy")
        case .startScreenshot, .pinClipboardImage:
            return L10n.tr("launcher.keycap.run")
        }
    }

    private static func dynamicColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }
}
