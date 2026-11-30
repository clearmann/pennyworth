import AppKit
import ApplicationServices
import Carbon

enum SelectionCaptureMethod: Equatable, Sendable {
    case accessibility
    case clipboardFallback
}

enum SelectionCaptureOutcome: Equatable, Sendable {
    case captured(text: String, method: SelectionCaptureMethod)
    case empty(accessibilityTrusted: Bool)
}

@MainActor protocol SelectionTextCapturing: AnyObject {
    func captureSelectedText() async -> SelectionCaptureOutcome
}

@MainActor protocol AccessibilitySelectionReading: AnyObject {
    func readSelectedText() -> String?
}

@MainActor protocol SyntheticCopyPerforming: AnyObject {
    func sendCommandC()
    func waitForModifierReleaseIfNeeded() async
}

/// Captures a lossless multi-type snapshot of an NSPasteboard so synthetic Cmd+C
/// never overwrites the user's existing clipboard (including images, RTF, or files).
struct PasteboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]

    @MainActor
    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let captured = (pasteboard.pasteboardItems ?? []).map { item -> [NSPasteboard.PasteboardType: Data] in
            var representation: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    representation[type] = data
                }
            }
            return representation
        }.filter { !$0.isEmpty }
        return PasteboardSnapshot(items: captured)
    }

    @MainActor
    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restoredItems: [NSPasteboardItem] = items.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restoredItems)
    }
}

/// Reads currently selected text via macOS Accessibility API without touching the clipboard.
@MainActor final class SystemAccessibilitySelectionReader: AccessibilitySelectionReading {
    func readSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusStatus == .success, let focusedRef else { return nil }
        let focusedElement = focusedRef as! AXUIElement

        // 1. Direct AXSelectedText attribute (works across AppKit, Xcode, Terminal, Notes, Safari, etc.)
        var selectedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        ) == .success, let text = selectedRef as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return text
            }
        }

        // 2. Parameterized AXStringForRange fallback for controls that expose range rather than text directly.
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        ) == .success, let rangeRef {
            var rangedTextRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                focusedElement,
                kAXStringForRangeParameterizedAttribute as CFString,
                rangeRef,
                &rangedTextRef
            ) == .success, let text = rangedTextRef as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return text
                }
            }
        }

        return nil
    }
}

/// Posts an isolated synthetic Command+C keystroke via CGEvent.
@MainActor final class CGEventSyntheticCopyPerformer: SyntheticCopyPerforming {
    private static let modifierReleasePollIntervalNs: UInt64 = 12_000_000
    private static let maxModifierWaitAttempts = 6

    func waitForModifierReleaseIfNeeded() async {
        // Users typically trigger selection translation with Option/Control/Shift combos (e.g. ⌥D).
        // Briefly yielding if non-Command modifiers are still held prevents Electron/Chromium apps
        // from interpreting our synthetic Cmd+C as Option+Cmd+C.
        let blockingFlags: CGEventFlags = [.maskAlternate, .maskControl, .maskShift]
        for _ in 0..<Self.maxModifierWaitAttempts {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if flags.intersection(blockingFlags).isEmpty {
                return
            }
            try? await Task.sleep(nanoseconds: Self.modifierReleasePollIntervalNs)
        }
    }

    func sendCommandC() {
        let source = CGEventSource(stateID: .privateState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

/// Two-stage selection text capturer:
/// 1. Try silent Accessibility (`AXUIElement`) read first.
/// 2. Fall back to lossless pasteboard snapshot + synthetic Cmd+C + restore
///    while suspending Pennyworth's ClipboardMonitor so history is never polluted.
@MainActor final class SelectionTextCapturer: SelectionTextCapturing {
    private let accessibility: AccessibilityAccessing
    private let axReader: AccessibilitySelectionReading
    private let copyPerformer: SyntheticCopyPerforming
    private let pasteboard: NSPasteboard
    private let isFrontmostSelf: () -> Bool
    private let suspendClipboardMonitor: () -> Void
    private let resumeClipboardMonitor: () -> Void
    private let pollIntervalNs: UInt64
    private let maxPollAttempts: Int

    init(
        accessibility: AccessibilityAccessing = SystemAccessibilityAccess(),
        axReader: AccessibilitySelectionReading? = nil,
        copyPerformer: SyntheticCopyPerforming? = nil,
        pasteboard: NSPasteboard = .general,
        isFrontmostSelf: @escaping () -> Bool = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == NSRunningApplication.current.processIdentifier
        },
        suspendClipboardMonitor: @escaping () -> Void = {},
        resumeClipboardMonitor: @escaping () -> Void = {},
        pollIntervalNs: UInt64 = 15_000_000,
        maxPollAttempts: Int = 14
    ) {
        self.accessibility = accessibility
        self.axReader = axReader ?? SystemAccessibilitySelectionReader()
        self.copyPerformer = copyPerformer ?? CGEventSyntheticCopyPerformer()
        self.pasteboard = pasteboard
        self.isFrontmostSelf = isFrontmostSelf
        self.suspendClipboardMonitor = suspendClipboardMonitor
        self.resumeClipboardMonitor = resumeClipboardMonitor
        self.pollIntervalNs = pollIntervalNs
        self.maxPollAttempts = maxPollAttempts
    }

    func captureSelectedText() async -> SelectionCaptureOutcome {
        let trusted = accessibility.isTrusted()
        guard trusted else {
            return .empty(accessibilityTrusted: false)
        }

        // Stage 1: Silent AX read (zero clipboard churn, works even in native views).
        if let axText = axReader.readSelectedText() {
            let trimmed = axText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return .captured(text: trimmed, method: .accessibility)
            }
        }

        // Avoid sending synthetic Cmd+C back into Pennyworth itself.
        guard !isFrontmostSelf() else {
            return .empty(accessibilityTrusted: true)
        }

        // Stage 2: Safe synthetic Cmd+C fallback for browsers / Electron / PDF apps.
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        let baselineCount = pasteboard.changeCount
        suspendClipboardMonitor()
        defer {
            snapshot.restore(to: pasteboard)
            resumeClipboardMonitor()
        }

        await copyPerformer.waitForModifierReleaseIfNeeded()
        copyPerformer.sendCommandC()

        var copiedText: String?
        for _ in 0..<maxPollAttempts {
            if pasteboard.changeCount != baselineCount {
                if let candidate = pasteboard.string(forType: .string) {
                    let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        copiedText = trimmed
                    }
                }
                break
            }
            if pollIntervalNs > 0 {
                try? await Task.sleep(nanoseconds: pollIntervalNs)
            }
        }

        if let copiedText {
            return .captured(text: copiedText, method: .clipboardFallback)
        }
        return .empty(accessibilityTrusted: true)
    }
}
