@testable import Pennyworth
import AppKit
import Carbon
import XCTest

@MainActor private final class FakeSelectionCapturer: SelectionTextCapturing {
    var outcome: SelectionCaptureOutcome = .empty(accessibilityTrusted: true)
    func captureSelectedText() async -> SelectionCaptureOutcome { outcome }
}

@MainActor private final class FakeSpeaker: TextSpeaking {
    private(set) var activeTag: String?
    var onStateChanged: ((String?) -> Void)?
    private(set) var spoken: [(text: String, language: TranslationLanguage, tag: String)] = []
    private(set) var stopCount = 0

    func toggleSpeak(_ text: String, language: TranslationLanguage, tag: String) {
        if activeTag == tag {
            stop()
            return
        }
        activeTag = tag
        spoken.append((text, language, tag))
        onStateChanged?(tag)
    }

    func stop() {
        stopCount += 1
        activeTag = nil
        onStateChanged?(nil)
    }
}

private final class FakeTranslationService: TranslationServicing, @unchecked Sendable {
    var dictionaryResult: SystemDictionaryEntry?
    var translateHandler: ((String, TranslationLanguage, TranslationLanguage, TranslationEngineKind?, (@Sendable (String) async -> Void)?) async throws -> TranslationResult)?

    func lookupSystemDictionary(for text: String, enabled: Bool) -> SystemDictionaryEntry? {
        enabled ? dictionaryResult : nil
    }

    func resolveLanguages(
        text: String,
        sourcePreference: TranslationLanguage,
        targetPreference: TranslationLanguage,
        settings: TranslationSettings
    ) -> ResolvedLanguagePair {
        NaturalLanguageDetector.resolveLanguages(
            text: text,
            sourcePreference: sourcePreference,
            targetPreference: targetPreference,
            primary: settings.primaryLanguage,
            secondary: settings.secondaryLanguage
        )
    }

    func translate(
        text: String,
        sourcePreference: TranslationLanguage,
        targetPreference: TranslationLanguage,
        engineOverride: TranslationEngineKind?,
        settings: TranslationSettings,
        onDelta: (@Sendable (String) async -> Void)?
    ) async throws -> TranslationResult {
        if let translateHandler {
            return try await translateHandler(text, sourcePreference, targetPreference, engineOverride, onDelta)
        }
        return TranslationResult(
            translatedText: "译:\(text)",
            detectedSourceLanguage: .en,
            targetLanguage: .zhHans,
            engine: engineOverride ?? settings.engine
        )
    }

    func testOpenAIConnection(config: OpenAITranslationConfig, apiKeyOverride: String?) async throws -> (output: String, latencyMs: Int) {
        ("你好", 42)
    }
}

final class TranslationSessionAndUITests: XCTestCase {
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

    @MainActor private func waitUntil(timeout: TimeInterval = 2.0, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Panel Top-Right Anchor & Clamping

    @MainActor func testPanelClampedFrameAnchorsTopRightAndClampsInsideScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let size = TranslationPanel.defaultSize

        // Default (nil preferredOrigin): always anchored to the top-right corner.
        let topRight = TranslationPanel.clampedFrame(
            size: size,
            preferredOrigin: nil,
            screenVisibleFrame: screen
        )
        XCTAssertEqual(topRight.maxX, screen.maxX - TranslationPanel.topRightHorizontalMargin)
        XCTAssertEqual(topRight.maxY, screen.maxY - TranslationPanel.topRightTopMargin)

        // Saved origin restored when inside bounds
        let savedFrame = TranslationPanel.clampedFrame(
            size: size,
            preferredOrigin: NSPoint(x: 300, y: 200),
            screenVisibleFrame: screen
        )
        XCTAssertEqual(savedFrame.origin, NSPoint(x: 300, y: 200))

        // Out-of-bounds preferred origin is safely clamped inside screen
        let clamped = TranslationPanel.clampedFrame(
            size: size,
            preferredOrigin: NSPoint(x: 5000, y: -500),
            screenVisibleFrame: screen
        )
        XCTAssertLessThanOrEqual(clamped.maxX, screen.maxX - 12)
        XCTAssertGreaterThanOrEqual(clamped.minY, screen.minY + 12)
    }

    @MainActor func testDictionaryPartAbbreviationsAndResultCollapseAndExternalLinks() async throws {
        _ = NSApplication.shared
        let adj = TranslationDictionaryPart(partOfSpeech: "adjective", meanings: ["本地", "当地"])
        let noun = TranslationDictionaryPart(partOfSpeech: "noun", meanings: ["本地", "慢车"])
        XCTAssertEqual(adj.abbreviatedPartOfSpeech, "adj.")
        XCTAssertEqual(noun.abbreviatedPartOfSpeech, "n.")

        let formatted = TranslationViewController.formatDictionaryParts([adj, noun]).string
        XCTAssertTrue(formatted.contains("adj.  本地; 当地"))
        XCTAssertTrue(formatted.contains("n.  本地; 慢车"))

        var openedURLs: [URL] = []
        let service = FakeTranslationService()
        let finished = expectation(description: "dictionary translation completed")
        service.translateHandler = { _, _, _, _, _ in
            defer { finished.fulfill() }
            return TranslationResult(
                translatedText: "当地的",
                detectedSourceLanguage: .en,
                targetLanguage: .zhHans,
                engine: .googleWeb,
                dictionaryParts: [adj, noun]
            )
        }
        let controller = TranslationSessionController(
            settingsProvider: { .defaults },
            capturer: FakeSelectionCapturer(),
            service: service,
            speaker: FakeSpeaker(),
            pasteboard: pasteboard,
            openURL: { url in
                openedURLs.append(url)
                return true
            }
        )
        controller.panel.animationBehavior = .none
        defer { controller.hidePanel(restoreFocus: false) }

        controller.openInputTranslation()
        controller.viewController.setSourceText("Local", focusInput: false)
        controller.startTranslation(text: "Local", source: .auto, target: .auto, engine: .googleWeb)
        await fulfillment(of: [finished], timeout: 2.0)
        await waitUntil { controller.viewController.currentTranslatedText == "当地的" }

        let views = descendants(controller.viewController.view)
        let headline = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityIdentifier() == "translation.word_headline"
        })
        XCTAssertFalse(headline.isHidden)
        XCTAssertEqual(headline.stringValue, "Local")

        // Collapse / expand result card
        let collapseButton = try XCTUnwrap(views.compactMap { $0 as? TranslationIconButton }.first {
            $0.accessibilityIdentifier() == "translation.result.collapse"
        })
        XCTAssertFalse(controller.viewController.isResultCollapsed)
        collapseButton.performClick(nil)
        XCTAssertTrue(controller.viewController.isResultCollapsed)
        collapseButton.performClick(nil)
        XCTAssertFalse(controller.viewController.isResultCollapsed)

        // Top header bar only contains the Pin button (no top-right dictionary/browser/settings buttons)
        let headerBar = try XCTUnwrap(views.first {
            $0.accessibilityIdentifier() == "translation.header"
        })
        let headerButtons = descendants(headerBar).compactMap { $0 as? TranslationIconButton }
        XCTAssertEqual(headerButtons.map { $0.accessibilityIdentifier() }, ["translation.pin"])

        // Only the result-card bottom link button opens Google Translate in browser
        let browserButtons = views.compactMap { $0 as? TranslationIconButton }.filter {
            $0.accessibilityLabel() == L10n.tr("translation.action.open_in_browser")
        }
        XCTAssertEqual(browserButtons.count, 1)
        browserButtons[0].performClick(nil)

        XCTAssertEqual(openedURLs.count, 1)
        XCTAssertEqual(openedURLs.first?.host, "translate.google.com")
    }

    @MainActor func testOptionalRenderTranslationPanelSnapshots() async throws {
        guard let outputDir = ProcessInfo.processInfo.environment["PENNYWORTH_TRANSLATION_SNAPSHOT_DIR"],
              !outputDir.isEmpty else {
            return
        }
        _ = NSApplication.shared
        defer { AppLocalization.configure(language: .system) }
        AppLocalization.configure(language: .simplifiedChinese)

        let destination = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        let service = FakeTranslationService()
        service.translateHandler = { _, _, _, _, _ in
            TranslationResult(
                translatedText: "当地的",
                detectedSourceLanguage: .en,
                targetLanguage: .zhHans,
                engine: .googleWeb,
                dictionaryParts: [
                    TranslationDictionaryPart(partOfSpeech: "adjective", meanings: ["本地", "当地", "地方", "地方性", "乡土", "地区性", "局部的"]),
                    TranslationDictionaryPart(partOfSpeech: "noun", meanings: ["本地", "慢车"]),
                ]
            )
        }
        let controller = TranslationSessionController(
            settingsProvider: { TranslationSettings(enableSystemDictionary: false) },
            capturer: FakeSelectionCapturer(),
            service: service,
            speaker: FakeSpeaker(),
            pasteboard: pasteboard
        )
        controller.panel.animationBehavior = .none
        defer { controller.hidePanel(restoreFocus: false) }

        controller.openInputTranslation()
        controller.viewController.setSourceText("Local", focusInput: false)
        controller.startTranslation(text: "Local", source: .auto, target: .auto, engine: .googleWeb)
        try await Task.sleep(nanoseconds: 60_000_000)

        let content = try XCTUnwrap(controller.panel.contentView)
        for (name, appearance) in [("translation-light.png", NSAppearance.Name.aqua), ("translation-dark.png", NSAppearance.Name.darkAqua)] {
            controller.panel.appearance = NSAppearance(named: appearance)
            content.needsLayout = true
            content.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: destination.appendingPathComponent(name))
        }
    }

    // MARK: - Session Controller State Machine

    @MainActor func testSelectionCaptureStreamsTranslationShowsDictionaryAndSupportsCopy() async throws {
        _ = NSApplication.shared
        let capturer = FakeSelectionCapturer()
        capturer.outcome = .captured(text: "consistency", method: .accessibility)
        let service = FakeTranslationService()
        service.dictionaryResult = SystemDictionaryEntry(term: "consistency", definition: "n. 一致性")

        let finished = expectation(description: "translation completed")
        service.translateHandler = { text, _, _, engine, onDelta in
            await onDelta?("一致")
            await onDelta?("性")
            defer { finished.fulfill() }
            return TranslationResult(
                translatedText: "一致性",
                detectedSourceLanguage: .en,
                targetLanguage: .zhHans,
                engine: engine ?? .googleWeb,
                phonetic: "kənˈsistənsē"
            )
        }

        let speaker = FakeSpeaker()
        var willPresentCount = 0
        let controller = TranslationSessionController(
            settingsProvider: { .defaults },
            capturer: capturer,
            service: service,
            speaker: speaker,
            pasteboard: pasteboard
        )
        controller.panel.animationBehavior = .none
        controller.onWillPresent = { willPresentCount += 1 }
        defer { controller.hidePanel(restoreFocus: false) }

        controller.triggerSelectionTranslation()
        await fulfillment(of: [finished], timeout: 2.0)
        await waitUntil { controller.viewController.currentTranslatedText == "一致性" }

        XCTAssertEqual(willPresentCount, 1)
        XCTAssertEqual(controller.viewController.sourceTextView.string, "consistency")
        XCTAssertEqual(controller.viewController.dictionaryEntry?.definition, "n. 一致性")
        XCTAssertEqual(controller.viewController.currentTranslatedText, "一致性")

        controller.viewController.copyCurrentTranslation()
        XCTAssertEqual(pasteboard.string(forType: .string), "一致性")
    }

    @MainActor func testEscapeRestoresFocusWhileResignKeyRespectsPinState() async throws {
        _ = NSApplication.shared
        let capturer = FakeSelectionCapturer()
        capturer.outcome = .empty(accessibilityTrusted: false)
        let service = FakeTranslationService()
        let speaker = FakeSpeaker()
        var restoredCount = 0

        let controller = TranslationSessionController(
            settingsProvider: { .defaults },
            capturer: capturer,
            service: service,
            speaker: speaker,
            pasteboard: pasteboard
        )
        controller.panel.animationBehavior = .none
        controller.onDismissRestoreFocus = { restoredCount += 1 }

        controller.openInputTranslation()
        XCTAssertTrue(controller.isPanelVisible)

        // When pinned, resigning key must NOT hide the panel and must NOT restore focus.
        controller.viewController.setPinned(true)
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: controller.panel))
        XCTAssertTrue(controller.isPanelVisible)
        XCTAssertEqual(restoredCount, 0)

        // Unpinned resign key hides without restoring focus (matches Pennyworth focus contract).
        controller.viewController.setPinned(false)
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: controller.panel))
        XCTAssertFalse(controller.isPanelVisible)
        XCTAssertEqual(restoredCount, 0)

        // Escape dismisses, stops speech, and restores focus.
        controller.openInputTranslation()
        controller.dismissByEscape()
        XCTAssertFalse(controller.isPanelVisible)
        XCTAssertEqual(restoredCount, 1)
        XCTAssertGreaterThanOrEqual(speaker.stopCount, 1)
    }

    @MainActor func testStaleTranslationResultIsIgnoredWhenNewerRequestStarts() async throws {
        _ = NSApplication.shared
        let service = FakeTranslationService()
        let secondDone = expectation(description: "second translation finished")

        service.translateHandler = { text, _, _, _, _ in
            if text == "slow" {
                try await Task.sleep(nanoseconds: 150_000_000)
                return TranslationResult(translatedText: "慢结果", detectedSourceLanguage: .en, targetLanguage: .zhHans, engine: .googleWeb)
            }
            defer { secondDone.fulfill() }
            return TranslationResult(translatedText: "快结果", detectedSourceLanguage: .en, targetLanguage: .zhHans, engine: .googleWeb)
        }

        let controller = TranslationSessionController(
            settingsProvider: { .defaults },
            capturer: FakeSelectionCapturer(),
            service: service,
            speaker: FakeSpeaker(),
            pasteboard: pasteboard
        )
        controller.panel.animationBehavior = .none
        defer { controller.hidePanel(restoreFocus: false) }

        controller.startTranslation(text: "slow", source: .auto, target: .auto, engine: .googleWeb)
        controller.startTranslation(text: "fast", source: .auto, target: .auto, engine: .googleWeb)

        await fulfillment(of: [secondDone], timeout: 2.0)
        try await Task.sleep(nanoseconds: 180_000_000)

        XCTAssertEqual(controller.viewController.currentTranslatedText, "快结果")
    }

    @MainActor func testMissingAPIKeyShowsActionableFailedState() async throws {
        _ = NSApplication.shared
        let service = FakeTranslationService()
        let failed = expectation(description: "missing key error")
        service.translateHandler = { _, _, _, _, _ in
            defer { failed.fulfill() }
            throw TranslationError.missingAPIKey
        }

        let controller = TranslationSessionController(
            settingsProvider: { TranslationSettings(engine: .openAICompatible) },
            capturer: FakeSelectionCapturer(),
            service: service,
            speaker: FakeSpeaker(),
            pasteboard: pasteboard
        )
        controller.panel.animationBehavior = .none
        defer { controller.hidePanel(restoreFocus: false) }

        controller.startTranslation(text: "hello", source: .auto, target: .auto, engine: .openAICompatible)
        await fulfillment(of: [failed], timeout: 2.0)
        await waitUntil {
            if case .failed = controller.viewController.resultState { return true }
            return false
        }

        if case .failed(_, let missingKey) = controller.viewController.resultState {
            XCTAssertTrue(missingKey)
        } else {
            XCTFail("Expected .failed(missingAPIKey: true), got \(controller.viewController.resultState)")
        }
    }

    @MainActor func testGoogleRateLimitShowsCleanMessageAndBrowserFallbackButton() async throws {
        _ = NSApplication.shared
        let service = FakeTranslationService()
        let rateLimited = expectation(description: "google rate limit error")
        service.translateHandler = { _, _, _, _, _ in
            defer { rateLimited.fulfill() }
            throw TranslationError.rateLimited(engine: .googleWeb)
        }

        var openedURLs: [URL] = []
        let controller = TranslationSessionController(
            settingsProvider: { TranslationSettings(engine: .googleWeb) },
            capturer: FakeSelectionCapturer(),
            service: service,
            speaker: FakeSpeaker(),
            pasteboard: pasteboard,
            openURL: { url in
                openedURLs.append(url)
                return true
            }
        )
        controller.panel.animationBehavior = .none
        defer { controller.hidePanel(restoreFocus: false) }

        controller.openInputTranslation()
        controller.viewController.setSourceText("C++ vite+aurmise", focusInput: false)
        controller.startTranslation(text: "C++ vite+aurmise", source: .auto, target: .auto, engine: .googleWeb)
        await fulfillment(of: [rateLimited], timeout: 2.0)
        await waitUntil {
            if case .failed = controller.viewController.resultState { return true }
            return false
        }

        let displayedError = controller.viewController.resultTextView.string
        XCTAssertTrue(displayedError.contains("429"))
        XCTAssertFalse(displayedError.lowercased().contains("<html"))

        let views = descendants(controller.viewController.view)
        let browserFallback = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "translation.error.open_in_browser"
        })
        XCTAssertFalse(browserFallback.isHidden)
        browserFallback.performClick(nil)

        XCTAssertEqual(openedURLs.count, 1)
        let openedURL = try XCTUnwrap(openedURLs.first)
        XCTAssertEqual(openedURL.host, "translate.google.com")
        XCTAssertTrue(openedURL.absoluteString.contains("C%2B%2B"))
        XCTAssertTrue(openedURL.absoluteString.contains("vite%2Baurmise"))

        // Switching to OpenAI missingAPIKey error hides the Google browser fallback button
        let openAIFailed = expectation(description: "openai missing key error")
        service.translateHandler = { _, _, _, _, _ in
            defer { openAIFailed.fulfill() }
            throw TranslationError.missingAPIKey
        }
        controller.viewController.applySettings(TranslationSettings(engine: .openAICompatible))
        controller.startTranslation(text: "hello", source: .auto, target: .auto, engine: .openAICompatible)
        await fulfillment(of: [openAIFailed], timeout: 2.0)
        await waitUntil {
            if case .failed(_, let missingKey) = controller.viewController.resultState { return missingKey }
            return false
        }
        XCTAssertTrue(browserFallback.isHidden)
    }

    // MARK: - Settings UI Integration

    @MainActor func testTranslationSettingsPagePersistsPreferencesKeychainAndTestsConnection() async throws {
        _ = NSApplication.shared
        defer { AppLocalization.configure(language: .system) }
        AppLocalization.configure(language: .simplifiedChinese)

        let suite = "TranslationSettingsUI.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let secretStore = InMemoryTranslationSecretStore()

        let testCalled = expectation(description: "connection test called")
        let windowController = SettingsWindowController(
            store: store,
            usage: UsageStore(defaults: defaults),
            mousePermissionProvider: { (.active, true) },
            translationSecretStore: secretStore,
            onTestTranslationConnection: { config, keyOverride in
                XCTAssertEqual(config.baseURL, "https://api.deepseek.com/v1")
                XCTAssertEqual(config.model, "deepseek-chat")
                XCTAssertEqual(keyOverride, "sk-deepseek-test")
                testCalled.fulfill()
                return ("你好", 88)
            }
        ) { try store.save($0) }
        windowController.window?.animationBehavior = .none
        windowController.showWindow(nil)
        defer { windowController.close() }

        XCTAssertTrue(SettingsWindowController.pageTitles.contains("翻译"))
        windowController.selectPage("翻译")
        XCTAssertEqual(windowController.selectedPageTitle, "翻译")

        let content = try XCTUnwrap(windowController.window?.contentView)
        let views = descendants(content)

        // Switch default engine to OpenAI-compatible (instant apply)
        let enginePopup = try XCTUnwrap(views.compactMap { $0 as? NSPopUpButton }.first {
            $0.accessibilityLabel() == "默认翻译引擎"
        })
        enginePopup.selectItem(at: 1)
        enginePopup.sendAction(enginePopup.action, to: enginePopup.target)
        XCTAssertEqual(store.settings.translation.engine, .openAICompatible)

        // Toggle remember window position (instant apply)
        let rememberSwitch = try XCTUnwrap(views.compactMap { $0 as? NSSwitch }.first {
            $0.accessibilityLabel() == "记住翻译窗口位置"
        })
        rememberSwitch.state = .on
        rememberSwitch.sendAction(rememberSwitch.action, to: rememberSwitch.target)
        XCTAssertTrue(store.settings.translation.rememberWindowPosition)

        // Fill Base URL, Model, API Key -> Test Connection -> Save API Settings
        let baseURLField = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "API Base URL"
        })
        let modelField = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "模型名称"
        })
        let apiKeyField = try XCTUnwrap(views.compactMap { $0 as? NSSecureTextField }.first {
            $0.accessibilityLabel() == "API Key"
        })
        baseURLField.stringValue = "https://api.deepseek.com/v1"
        modelField.stringValue = "deepseek-chat"
        apiKeyField.stringValue = "sk-deepseek-test"

        let testButton = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.title == "测试连接" })
        testButton.performClick(nil)
        await fulfillment(of: [testCalled], timeout: 2.0)

        let saveButton = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.title == "保存接口配置" })
        saveButton.performClick(nil)

        XCTAssertEqual(store.settings.translation.openAI.baseURL, "https://api.deepseek.com/v1")
        XCTAssertEqual(store.settings.translation.openAI.model, "deepseek-chat")
        XCTAssertEqual(try secretStore.apiKey(), "sk-deepseek-test")

        // Ensure API key is NOT leaked into UserDefaults JSON.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "launcher.settings.v1"))
        let persistedJSON = String(decoding: persistedData, as: UTF8.self)
        XCTAssertFalse(persistedJSON.contains("sk-deepseek-test"))

        // Clear API key button removes key from secret store
        let clearButton = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.title == L10n.tr("common.clear") })
        clearButton.performClick(nil)
        XCTAssertNil(try secretStore.apiKey())

        // Record a custom hotkey and clear it back to nil
        let recorder = try XCTUnwrap(views.compactMap { $0 as? HotKeyRecorderView }.first {
            $0.accessibilityLabel() == "划词翻译热键"
        })
        recorder.beginRecording()
        XCTAssertTrue(recorder.processKey(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(optionKey)))
        XCTAssertEqual(store.settings.translation.hotKey, .custom(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(optionKey)))

        // Invalid Base URL should fail validation and keep previous valid URL
        baseURLField.stringValue = "not-a-valid-url"
        saveButton.performClick(nil)
        XCTAssertEqual(store.settings.translation.openAI.baseURL, "https://api.deepseek.com/v1")
    }

    @MainActor func testPanelShortcutsSourceTextViewKeysSwapLanguagesAndEngineSwitch() async throws {
        _ = NSApplication.shared
        let service = FakeTranslationService()
        let speaker = FakeSpeaker()
        var persistedEngines: [TranslationEngineKind] = []
        var openedSettingsCount = 0

        let controller = TranslationSessionController(
            settingsProvider: { .defaults },
            onPersistEngine: { persistedEngines.append($0) },
            capturer: FakeSelectionCapturer(),
            service: service,
            speaker: speaker,
            pasteboard: pasteboard,
            onOpenSettings: { openedSettingsCount += 1 }
        )
        controller.panel.animationBehavior = .none
        defer { controller.hidePanel(restoreFocus: false) }

        controller.openInputTranslation()
        let vc = controller.viewController

        // Typing + Return triggers translation; Shift+Return inserts newline without submitting.
        vc.setSourceText("hello", focusInput: true)
        if let shiftEnter = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .shift,
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: UInt16(kVK_Return)
        ) {
            vc.sourceTextView.keyDown(with: shiftEnter)
            XCTAssertTrue(vc.sourceTextView.string.contains("\n"))
        }

        vc.setSourceText("hello", focusInput: true)
        if let enter = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: UInt16(kVK_Return)
        ) {
            vc.sourceTextView.keyDown(with: enter)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(vc.currentTranslatedText, "译:hello")

        // ⌘⇧C shortcut on panel copies translated text
        if let copyShortcut = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "C",
            charactersIgnoringModifiers: "c",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_C)
        ) {
            XCTAssertTrue(controller.panel.performKeyEquivalent(with: copyShortcut))
            XCTAssertEqual(pasteboard.string(forType: .string), "译:hello")
        }

        // Switch engine inside floating panel persists and re-translates
        let allViews = descendants(vc.view)
        let enginePopup = try XCTUnwrap(allViews.compactMap { $0 as? NSPopUpButton }.first {
            $0.accessibilityIdentifier() == "translation.engine"
        })
        enginePopup.selectItem(at: 1)
        enginePopup.sendAction(enginePopup.action, to: enginePopup.target)
        XCTAssertEqual(persistedEngines, [.openAICompatible])

        // Swap languages button swaps source & target and moves translated text into source
        let swapButton = try XCTUnwrap(allViews.compactMap { $0 as? TranslationIconButton }.first {
            $0.accessibilityLabel() == L10n.tr("translation.action.swap_languages")
        })
        swapButton.performClick(nil)
        XCTAssertEqual(vc.sourceLanguage, .zhHans)
        XCTAssertEqual(vc.targetLanguage, .en)

        // Speak source toggles speaker state
        let speakSource = try XCTUnwrap(allViews.compactMap { $0 as? TranslationIconButton }.first {
            $0.accessibilityLabel() == L10n.tr("translation.action.speak_source")
        })
        speakSource.performClick(nil)
        XCTAssertEqual(speaker.activeTag, "source")
        speakSource.performClick(nil)
        XCTAssertNil(speaker.activeTag)

        // Clear source resets state to idle
        let clearSource = try XCTUnwrap(allViews.compactMap { $0 as? TranslationIconButton }.first {
            $0.accessibilityLabel() == L10n.tr("translation.action.clear")
        })
        clearSource.performClick(nil)
        XCTAssertEqual(vc.sourceTextView.string, "")
        XCTAssertEqual(vc.resultState, .idle)

        // ⌘, opens Translation settings
        if let settingsShortcut = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: ",",
            charactersIgnoringModifiers: ",",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_Comma)
        ) {
            XCTAssertTrue(controller.panel.performKeyEquivalent(with: settingsShortcut))
            XCTAssertEqual(openedSettingsCount, 1)
        }

        // Escape on panel closes panel
        controller.openInputTranslation()
        if let escEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: UInt16(kVK_Escape)
        ) {
            XCTAssertTrue(controller.panel.performKeyEquivalent(with: escEvent))
            XCTAssertFalse(controller.isPanelVisible)
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
