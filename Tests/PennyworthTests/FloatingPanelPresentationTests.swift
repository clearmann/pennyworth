@testable import Pennyworth
import AppKit
import XCTest

final class FloatingPanelPresentationTests: XCTestCase {
    @MainActor func testFloatingPanelRootViewConfiguresContinuousMaskedVibrancySurface() throws {
        _ = NSApplication.shared
        let root = FloatingPanelRootView(frame: NSRect(x: 0, y: 0, width: 680, height: PennyworthTheme.collapsedPanelHeight))

        XCTAssertEqual(root.material, .hudWindow)
        XCTAssertEqual(root.blendingMode, .behindWindow)
        XCTAssertEqual(root.state, .active)
        XCTAssertEqual(root.layer?.cornerRadius, PennyworthTheme.panelCornerRadius)
        XCTAssertEqual(root.layer?.cornerCurve, .continuous)

        let mask = try XCTUnwrap(root.maskImage)
        XCTAssertEqual(mask.resizingMode, .stretch)
        XCTAssertGreaterThan(mask.capInsets.top, 0)
        XCTAssertGreaterThan(mask.capInsets.left, 0)

        // Verify the rendered mask actually clips all four corners (alpha == 0) while keeping the interior opaque.
        let cgMask = try XCTUnwrap(mask.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cgMask)
        let maxX = rep.pixelsWide - 1
        let maxY = rep.pixelsHigh - 1
        XCTAssertEqual(rep.colorAt(x: 0, y: 0)?.alphaComponent ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(rep.colorAt(x: maxX, y: 0)?.alphaComponent ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(rep.colorAt(x: 0, y: maxY)?.alphaComponent ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(rep.colorAt(x: maxX, y: maxY)?.alphaComponent ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.alphaComponent ?? -1, 1, accuracy: 0.01)
    }

    @MainActor func testLauncherUsesSingleVisualEffectLayerAndTransitionsThroughEmptyStatusAndExpandedStates() throws {
        _ = NSApplication.shared
        let name = "FloatingPanelTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = LauncherModel(
            settings: SettingsStore(defaults: defaults),
            usage: UsageStore(defaults: defaults),
            executor: TestExecutor()
        )
        let controller = LauncherViewController(model: model)
        var openedSettings = 0
        var dismissed = 0
        var lastHeight: CGFloat?
        controller.onSettings = { openedSettings += 1 }
        controller.onDismiss = { dismissed += 1 }
        controller.onHeightChanged = { lastHeight = $0 }
        controller.focusSearchField()

        let effectViews = descendants(controller.view).compactMap { $0 as? NSVisualEffectView }
        XCTAssertEqual(effectViews.count, 1)

        let table = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSTableView }.first)
        XCTAssertEqual(table.selectionHighlightStyle, .none)

        let header = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? SearchHeaderView }.first)
        let footer = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? StatusFooterView }.first)
        let scroll = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSScrollView }.first)
        let searchField = try XCTUnwrap(descendants(header).compactMap { $0 as? NSTextField }.first {
            $0.placeholderString != nil
        })

        // Idle empty state: single-row Spotlight capsule, no dividers, no footer, subtle settings icon visible.
        XCTAssertEqual(lastHeight, PennyworthTheme.collapsedPanelHeight)
        XCTAssertTrue(scroll.isHidden)
        XCTAssertTrue(footer.isHidden)
        XCTAssertFalse(header.showsBottomDivider)
        XCTAssertTrue(header.badge.isHidden)
        XCTAssertFalse(header.settingsButton.isHidden)
        XCTAssertEqual(searchField.placeholderString, L10n.tr("launcher.search_placeholder"))
        XCTAssertNotNil(searchField.placeholderAttributedString)

        header.settingsButton.onTap?()
        XCTAssertEqual(openedSettings, 1)

        // Status-only state (0 results, error message): single hairline divider between header and footer, no dead gap.
        model.updateQuery("=1/0")
        XCTAssertEqual(lastHeight, PennyworthTheme.statusOnlyPanelHeight)
        XCTAssertTrue(scroll.isHidden)
        XCTAssertFalse(footer.isHidden)
        XCTAssertFalse(header.showsBottomDivider)
        XCTAssertTrue(footer.showsTopDivider)

        // Expanded state with results: mode badge replaces gear icon, both dividers active, footer actions wired.
        model.updateQuery("=23*17")
        XCTAssertEqual(lastHeight, PennyworthTheme.expandedChromeHeight + PennyworthTheme.rowHeight)
        XCTAssertFalse(scroll.isHidden)
        XCTAssertFalse(footer.isHidden)
        XCTAssertTrue(header.showsBottomDivider)
        XCTAssertTrue(footer.showsTopDivider)
        XCTAssertFalse(header.badge.isHidden)
        XCTAssertTrue(header.settingsButton.isHidden)
        let calcLabels = descendants(header.badge).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertEqual(calcLabels, [L10n.tr("launcher.badge.calculator")])

        footer.onSettingsTap?()
        XCTAssertEqual(openedSettings, 2)
        footer.onDismissTap?()
        XCTAssertEqual(dismissed, 1)

        model.endSession()
    }

    @MainActor func testClipboardPanelUsesSingleVisualEffectLayerUpdatesTypeBadgeAndCollapsesEmptyState() throws {
        _ = NSApplication.shared
        let image = NSImage(size: NSSize(width: 64, height: 64))
        let picture = ClipboardItem(content: .image(image, size: image.size), timestamp: Date())
        let text = ClipboardItem(content: .text("hello world"), timestamp: Date())
        let controller = ClipboardHistoryViewController(
            model: ClipboardHistoryModel(items: [picture, text]),
            onRestore: { _ in }
        )
        var lastHeight: CGFloat?
        controller.onHeightChanged = { lastHeight = $0 }
        _ = controller.view

        let effectViews = descendants(controller.view).compactMap { $0 as? NSVisualEffectView }
        XCTAssertEqual(effectViews.count, 1)

        let table = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSTableView }.first)
        XCTAssertEqual(table.selectionHighlightStyle, .none)

        let header = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? SearchHeaderView }.first)
        let footer = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? StatusFooterView }.first)
        XCTAssertTrue(header.settingsButton.isHidden)
        XCTAssertTrue(header.showsBottomDivider)
        XCTAssertTrue(footer.showsTopDivider)

        let imageLabels = descendants(header.badge).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertEqual(imageLabels, [L10n.tr("clipboard.badge.image")])

        let searchField = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSTextField }.first {
            $0.placeholderString != nil
        })
        let editor = NSTextView()
        _ = controller.control(searchField, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))
        let textLabels = descendants(header.badge).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertEqual(textLabels, [L10n.tr("clipboard.badge.text")])

        // Empty clipboard collapses results area to a clean single-divider status panel.
        controller.updateItems([])
        XCTAssertEqual(lastHeight, PennyworthTheme.statusOnlyPanelHeight)
        XCTAssertFalse(header.showsBottomDivider)
        XCTAssertTrue(footer.showsTopDivider)
        XCTAssertTrue(header.badge.isHidden)
    }

    @MainActor func testResultCellRendersCleanBorderlessSelectionAndHandlesEmptySubtitle() {
        _ = NSApplication.shared
        let cell = ResultCellView(identifier: NSUserInterfaceItemIdentifier("TestCell"))
        let result = SearchResult(
            id: "app:safari",
            title: "Safari",
            subtitle: "",
            symbol: "safari",
            action: .openApplication(URL(fileURLWithPath: "/Applications/Safari.app"))
        )
        cell.configure(result, icon: nil, selected: true, usesSymbolBackground: false)

        let subviewsWithBorders = cell.subviews.filter { ($0.layer?.borderWidth ?? 0) > 0 }
        XCTAssertTrue(subviewsWithBorders.isEmpty)
        XCTAssertEqual(cell.textField?.stringValue, "Safari")
    }

    @MainActor private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
