@testable import Pennyworth
import AppKit
import XCTest

private final class FakeAccessibilityAccess: AccessibilityAccessing {
    var trusted: Bool
    init(trusted: Bool) { self.trusted = trusted }
    func isTrusted() -> Bool { trusted }
    func requestTrust() -> Bool { trusted }
}

@MainActor private final class FakeAXSelectionReader: AccessibilitySelectionReading {
    var text: String?
    private(set) var callCount = 0
    func readSelectedText() -> String? {
        callCount += 1
        return text
    }
}

@MainActor private final class FakeSyntheticCopyPerformer: SyntheticCopyPerforming {
    private let pasteboard: NSPasteboard
    var textToCopy: String?
    private(set) var sendCount = 0

    init(pasteboard: NSPasteboard, textToCopy: String?) {
        self.pasteboard = pasteboard
        self.textToCopy = textToCopy
    }

    func waitForModifierReleaseIfNeeded() async {}

    func sendCommandC() {
        sendCount += 1
        if let textToCopy {
            pasteboard.clearContents()
            pasteboard.setString(textToCopy, forType: .string)
        }
    }
}

final class SelectionTextCapturerTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() {
        super.setUp()
        pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
    }

    override func tearDown() {
        pasteboard.clearContents()
        pasteboard.releaseGlobally()
        pasteboard = nil
        super.tearDown()
    }

    @MainActor func testUntrustedAccessibilityReturnsEmptyWithoutTouchingClipboard() async {
        pasteboard.setString("user clipboard", forType: .string)
        let axReader = FakeAXSelectionReader()
        axReader.text = "should not read"
        let copy = FakeSyntheticCopyPerformer(pasteboard: pasteboard, textToCopy: "should not copy")
        let capturer = SelectionTextCapturer(
            accessibility: FakeAccessibilityAccess(trusted: false),
            axReader: axReader,
            copyPerformer: copy,
            pasteboard: pasteboard,
            isFrontmostSelf: { false },
            pollIntervalNs: 0
        )

        let outcome = await capturer.captureSelectedText()
        XCTAssertEqual(outcome, .empty(accessibilityTrusted: false))
        XCTAssertEqual(axReader.callCount, 0)
        XCTAssertEqual(copy.sendCount, 0)
        XCTAssertEqual(pasteboard.string(forType: .string), "user clipboard")
    }

    @MainActor func testAccessibilitySelectionWinsWithoutSyntheticCopy() async {
        pasteboard.setString("untouched clipboard", forType: .string)
        let axReader = FakeAXSelectionReader()
        axReader.text = "  Eventual consistency  "
        let copy = FakeSyntheticCopyPerformer(pasteboard: pasteboard, textToCopy: "fallback")
        var suspendCalls = 0

        let capturer = SelectionTextCapturer(
            accessibility: FakeAccessibilityAccess(trusted: true),
            axReader: axReader,
            copyPerformer: copy,
            pasteboard: pasteboard,
            isFrontmostSelf: { false },
            suspendClipboardMonitor: { suspendCalls += 1 },
            pollIntervalNs: 0
        )

        let outcome = await capturer.captureSelectedText()
        XCTAssertEqual(outcome, .captured(text: "Eventual consistency", method: .accessibility))
        XCTAssertEqual(copy.sendCount, 0)
        XCTAssertEqual(suspendCalls, 0)
        XCTAssertEqual(pasteboard.string(forType: .string), "untouched clipboard")
    }

    @MainActor func testClipboardFallbackCapturesRestoresMultiTypePasteboardAndProtectsClipboardMonitor() async {
        // Seed pasteboard with multi-type data (plain text + custom binary representation).
        let customType = NSPasteboard.PasteboardType("com.clearmann.pennyworth.test.custom")
        let originalItem = NSPasteboardItem()
        originalItem.setString("original clipboard text", forType: .string)
        originalItem.setData(Data([0xDE, 0xAD, 0xBE, 0xEF]), forType: customType)
        pasteboard.writeObjects([originalItem])

        let monitor = ClipboardMonitor(pasteboard: pasteboard)
        let axReader = FakeAXSelectionReader()
        axReader.text = nil
        let copy = FakeSyntheticCopyPerformer(pasteboard: pasteboard, textToCopy: "Selected inside Chrome")

        let capturer = SelectionTextCapturer(
            accessibility: FakeAccessibilityAccess(trusted: true),
            axReader: axReader,
            copyPerformer: copy,
            pasteboard: pasteboard,
            isFrontmostSelf: { false },
            suspendClipboardMonitor: { monitor.suspend() },
            resumeClipboardMonitor: { monitor.resume() },
            pollIntervalNs: 0,
            maxPollAttempts: 3
        )

        let outcome = await capturer.captureSelectedText()
        XCTAssertEqual(outcome, .captured(text: "Selected inside Chrome", method: .clipboardFallback))
        XCTAssertEqual(copy.sendCount, 1)

        // Original multi-type clipboard must be losslessly restored.
        XCTAssertEqual(pasteboard.string(forType: .string), "original clipboard text")
        XCTAssertEqual(pasteboard.data(forType: customType), Data([0xDE, 0xAD, 0xBE, 0xEF]))

        // ClipboardMonitor must not record the transient copy or restore.
        XCTAssertFalse(monitor.isSuspended)
        XCTAssertNil(monitor.checkPasteboard())
    }

    @MainActor func testClipboardFallbackReturnsEmptyWhenNothingSelectedAndSkipsSelfFrontmost() async {
        pasteboard.setString("keep me", forType: .string)
        let axReader = FakeAXSelectionReader()
        let copy = FakeSyntheticCopyPerformer(pasteboard: pasteboard, textToCopy: nil)

        let capturer = SelectionTextCapturer(
            accessibility: FakeAccessibilityAccess(trusted: true),
            axReader: axReader,
            copyPerformer: copy,
            pasteboard: pasteboard,
            isFrontmostSelf: { false },
            pollIntervalNs: 0,
            maxPollAttempts: 2
        )
        let emptyOutcome = await capturer.captureSelectedText()
        XCTAssertEqual(emptyOutcome, .empty(accessibilityTrusted: true))
        XCTAssertEqual(copy.sendCount, 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "keep me")

        // When Pennyworth itself is frontmost, synthetic Cmd+C must not fire.
        let selfCapturer = SelectionTextCapturer(
            accessibility: FakeAccessibilityAccess(trusted: true),
            axReader: axReader,
            copyPerformer: copy,
            pasteboard: pasteboard,
            isFrontmostSelf: { true },
            pollIntervalNs: 0
        )
        let selfOutcome = await selfCapturer.captureSelectedText()
        XCTAssertEqual(selfOutcome, .empty(accessibilityTrusted: true))
        XCTAssertEqual(copy.sendCount, 1)
    }
}
