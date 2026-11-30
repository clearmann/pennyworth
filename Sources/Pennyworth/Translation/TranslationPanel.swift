import AppKit
import Carbon

/// Bob / Easydict-style floating translation panel anchored by default to the
/// top-right corner of the active screen.
@MainActor final class TranslationPanel: NSPanel {
    static let defaultSize = NSSize(width: 400, height: 428)
    static let minPanelSize = NSSize(width: 360, height: 280)
    static let maxPanelSize = NSSize(width: 680, height: 780)
    static let topRightHorizontalMargin: CGFloat = 16
    static let topRightTopMargin: CGFloat = 12

    var onEscape: (() -> Void)?
    var onCopyTranslationShortcut: (() -> Void)?
    var onOpenSettingsShortcut: (() -> Void)?

    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        minSize = Self.minPanelSize
        maxSize = Self.maxPanelSize
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape dismisses when not composing IME text.
        if event.keyCode == UInt16(kVK_Escape), flags.isEmpty {
            if let textView = firstResponder as? NSTextView, textView.hasMarkedText() {
                return super.performKeyEquivalent(with: event)
            }
            onEscape?()
            return true
        }

        // ⌘⇧C copies current translated text regardless of focus.
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "c" {
            onCopyTranslationShortcut?()
            return true
        }

        // ⌘, opens Translation settings.
        if flags == .command, event.charactersIgnoringModifiers == "," {
            onOpenSettingsShortcut?()
            return true
        }

        // Standard editing shortcuts for accessory apps without an Edit menu.
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "c":
                return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            case "v":
                return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
            case "x":
                return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
            case "a":
                return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
            case "z":
                return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
            default:
                break
            }
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
        }

        return super.performKeyEquivalent(with: event)
    }

    /// Computes the panel frame anchored to the top-right corner of `screenVisibleFrame`
    /// by default (or restores `preferredOrigin` when the user opts into remembering position),
    /// always clamping the full panel inside the screen's visible area.
    static func clampedFrame(
        size: NSSize,
        preferredOrigin: NSPoint?,
        screenVisibleFrame: NSRect
    ) -> NSRect {
        let width = min(size.width, max(minPanelSize.width, screenVisibleFrame.width - 24))
        let height = min(size.height, max(minPanelSize.height, screenVisibleFrame.height - 24))

        let rawX: CGFloat
        let rawY: CGFloat
        if let preferredOrigin {
            rawX = preferredOrigin.x
            rawY = preferredOrigin.y
        } else {
            // Always anchor cleanly to the top-right corner below the menu bar.
            rawX = screenVisibleFrame.maxX - width - topRightHorizontalMargin
            rawY = screenVisibleFrame.maxY - height - topRightTopMargin
        }

        let minX = screenVisibleFrame.minX + 12
        let maxX = max(minX, screenVisibleFrame.maxX - width - 12)
        let minY = screenVisibleFrame.minY + 12
        let maxY = max(minY, screenVisibleFrame.maxY - height - 12)

        let clampedX = min(max(rawX, minX), maxX)
        let clampedY = min(max(rawY, minY), maxY)
        return NSRect(x: clampedX, y: clampedY, width: width, height: height)
    }
}
