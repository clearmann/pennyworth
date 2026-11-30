import AppKit

/// Coordinates selection capture, floating translation panel presentation,
/// streaming translation cancellation, speech synthesis, and focus restoration.
@MainActor final class TranslationSessionController: NSObject, NSWindowDelegate {
    private let settingsProvider: () -> TranslationSettings
    private let onPersistEngine: (TranslationEngineKind) -> Void
    private let capturer: SelectionTextCapturing
    private let service: TranslationServicing
    private let speaker: TextSpeaking
    private let pasteboard: NSPasteboard
    private let onOpenSettings: () -> Void
    private let onOpenAccessibilitySettings: () -> Bool
    private let openURL: (URL) -> Bool
    private let screenProvider: () -> NSScreen?

    let panel: TranslationPanel
    let viewController: TranslationViewController

    private var captureTask: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    private var activeTranslationID = UUID()
    private var streamedTextBuffer = ""
    private var savedWindowOrigin: NSPoint?

    /// Called right before capturing selection / presenting the translation panel.
    /// AppDelegate uses this to capture frontmost app for Esc focus restore and hide other panels.
    var onWillPresent: (() -> Void)?
    /// Called only on Escape dismissal (matches Pennyworth's panel focus restoration contract).
    var onDismissRestoreFocus: (() -> Void)?

    var isPanelVisible: Bool {
        panel.isVisible
    }

    init(
        settingsProvider: @escaping () -> TranslationSettings,
        onPersistEngine: @escaping (TranslationEngineKind) -> Void = { _ in },
        capturer: SelectionTextCapturing,
        service: TranslationServicing,
        speaker: TextSpeaking? = nil,
        pasteboard: NSPasteboard = .general,
        onOpenSettings: @escaping () -> Void = {},
        onOpenAccessibilitySettings: @escaping () -> Bool = { false },
        openURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        screenProvider: @escaping () -> NSScreen? = {
            NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        }
    ) {
        self.settingsProvider = settingsProvider
        self.onPersistEngine = onPersistEngine
        self.capturer = capturer
        self.service = service
        self.speaker = speaker ?? SystemSpeechSynthesizer()
        self.pasteboard = pasteboard
        self.onOpenSettings = onOpenSettings
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.openURL = openURL
        self.screenProvider = screenProvider

        self.viewController = TranslationViewController()
        self.panel = TranslationPanel(
            contentRect: NSRect(origin: .zero, size: TranslationPanel.defaultSize),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.title = L10n.tr("translation.window_title")
        panel.contentViewController = viewController
        panel.delegate = self
        wireCallbacks()
    }

    // MARK: - Triggers

    /// Primary hotkey entry: captures selected text (AX first, Cmd+C fallback),
    /// then pops up the translation panel and starts translating immediately.
    /// When no text is selected, opens in input-translation mode with the source box focused.
    func triggerSelectionTranslation() {
        onWillPresent?()
        captureTask?.cancel()
        let currentSettings = settingsProvider()
        viewController.applySettings(currentSettings)

        captureTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.capturer.captureSelectedText()
            guard !Task.isCancelled else { return }
            self.presentAfterCapture(outcome, settings: self.settingsProvider())
        }
    }

    /// Menu-bar entry: opens the panel directly for manual typing without capturing selection.
    func openInputTranslation() {
        onWillPresent?()
        captureTask?.cancel()
        let currentSettings = settingsProvider()
        viewController.applySettings(currentSettings)
        viewController.setAccessibilityWarningVisible(false)
        presentPanel(settings: currentSettings)
        viewController.setSourceText("", focusInput: true)
        viewController.updateDictionaryEntry(nil)
        viewController.updateResultState(.idle)
    }

    func refreshSettings(_ settings: TranslationSettings) {
        viewController.applySettings(settings)
    }

    func dismissByEscape() {
        hidePanel(restoreFocus: true)
    }

    func hidePanel(restoreFocus: Bool = false) {
        captureTask?.cancel()
        captureTask = nil
        cancelActiveTranslation()
        speaker.stop()
        panel.orderOut(nil)
        if restoreFocus {
            onDismissRestoreFocus?()
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === panel else { return }
        guard !viewController.isPinned else { return }
        hidePanel(restoreFocus: false)
    }

    func windowDidMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === panel else { return }
        savedWindowOrigin = panel.frame.origin
    }

    // MARK: - Private Pipeline

    private func wireCallbacks() {
        panel.onEscape = { [weak self] in
            self?.dismissByEscape()
        }
        panel.onCopyTranslationShortcut = { [weak self] in
            self?.viewController.copyCurrentTranslation()
        }
        panel.onOpenSettingsShortcut = { [weak self] in
            self?.openSettingsFromPanel()
        }

        viewController.onTranslateRequested = { [weak self] text, source, target, engine in
            self?.startTranslation(text: text, source: source, target: target, engine: engine)
        }
        viewController.onCancelTranslation = { [weak self] in
            self?.cancelActiveTranslation()
        }
        viewController.onEngineChanged = { [weak self] engine in
            self?.onPersistEngine(engine)
        }
        viewController.onOpenSettings = { [weak self] in
            self?.openSettingsFromPanel()
        }
        viewController.onOpenAccessibilitySettings = { [weak self] in
            _ = self?.onOpenAccessibilitySettings()
        }
        viewController.onOpenInBrowser = { [weak self] text, source, target in
            self?.openGoogleTranslateInBrowser(text: text, source: source, target: target)
        }
        viewController.onSpeakRequested = { [weak self] text, language, tag in
            self?.speaker.toggleSpeak(text, language: language, tag: tag)
        }
        viewController.onCopyText = { [weak self] text in
            self?.copyToPasteboard(text)
        }
        viewController.onDismissByEscape = { [weak self] in
            self?.dismissByEscape()
        }
        viewController.onCloseButton = { [weak self] in
            self?.hidePanel(restoreFocus: false)
        }

        speaker.onStateChanged = { [weak self] activeTag in
            self?.viewController.updateSpeakingTag(activeTag)
        }
    }

    private func presentAfterCapture(_ outcome: SelectionCaptureOutcome, settings: TranslationSettings) {
        presentPanel(settings: settings)
        switch outcome {
        case .captured(let text, _):
            viewController.setAccessibilityWarningVisible(false)
            viewController.setSourceText(text, focusInput: false)
            startTranslation(
                text: text,
                source: viewController.sourceLanguage,
                target: viewController.targetLanguage,
                engine: viewController.selectedEngine
            )

        case .empty(let trusted):
            viewController.setAccessibilityWarningVisible(!trusted)
            viewController.setSourceText("", focusInput: true)
            viewController.updateDictionaryEntry(nil)
            viewController.updateResultState(.idle)
        }
    }

    private func presentPanel(settings: TranslationSettings) {
        // Keep pinned window stationary if already visible on screen.
        if !(panel.isVisible && viewController.isPinned), let screen = screenProvider() {
            let preferredOrigin = settings.rememberWindowPosition ? savedWindowOrigin : nil
            let frame = TranslationPanel.clampedFrame(
                size: panel.frame.size,
                preferredOrigin: preferredOrigin,
                screenVisibleFrame: screen.visibleFrame
            )
            panel.setFrame(frame, display: false)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    private func openGoogleTranslateInBrowser(text: String, source: TranslationLanguage, target: TranslationLanguage) {
        var components = URLComponents(string: "https://translate.google.com/")
        components?.queryItems = [
            URLQueryItem(name: "sl", value: source.googleCode),
            URLQueryItem(name: "tl", value: target.googleCode),
            URLQueryItem(name: "text", value: text),
            URLQueryItem(name: "op", value: "translate"),
        ]
        if let url = components?.url {
            _ = openURL(url)
        }
    }

    func startTranslation(
        text: String,
        source: TranslationLanguage,
        target: TranslationLanguage,
        engine: TranslationEngineKind
    ) {
        cancelActiveTranslation()
        speaker.stop()

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            viewController.updateDictionaryEntry(nil)
            viewController.updateResultState(.idle)
            return
        }

        let currentSettings = settingsProvider()
        let resolved = service.resolveLanguages(
            text: trimmed,
            sourcePreference: source,
            targetPreference: target,
            settings: currentSettings
        )
        viewController.updateResolvedLanguages(
            detectedSource: resolved.detectedSource,
            effectiveTarget: resolved.effectiveTarget
        )

        // Synchronous zero-latency local dictionary lookup for words/short phrases.
        let dictEntry = service.lookupSystemDictionary(
            for: trimmed,
            enabled: currentSettings.enableSystemDictionary
        )
        viewController.updateDictionaryEntry(dictEntry)

        let engineLabel = engine == .openAICompatible
            ? (currentSettings.openAI.trimmed.model.isEmpty ? engine.shortBadgeTitle : currentSettings.openAI.trimmed.model)
            : engine.shortBadgeTitle
        viewController.updateResultState(.loading(engineLabel: engineLabel))

        let requestID = UUID()
        activeTranslationID = requestID
        streamedTextBuffer = ""

        translationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.service.translate(
                    text: trimmed,
                    sourcePreference: source,
                    targetPreference: target,
                    engineOverride: engine,
                    settings: currentSettings,
                    onDelta: { [weak self] chunk in
                        await self?.appendStreamDelta(chunk, requestID: requestID, engineLabel: engineLabel)
                    }
                )
                guard !Task.isCancelled, self.activeTranslationID == requestID else { return }
                if let detected = result.detectedSourceLanguage {
                    self.viewController.updateResolvedLanguages(
                        detectedSource: detected,
                        effectiveTarget: result.targetLanguage
                    )
                }
                self.viewController.updateResultState(.completed(result))
            } catch is CancellationError {
                return
            } catch {
                guard self.activeTranslationID == requestID else { return }
                let missingKey = (error as? TranslationError) == .missingAPIKey
                self.viewController.updateResultState(
                    .failed(message: error.localizedDescription, missingAPIKey: missingKey)
                )
            }
        }
    }

    private func appendStreamDelta(_ chunk: String, requestID: UUID, engineLabel: String) {
        guard activeTranslationID == requestID else { return }
        streamedTextBuffer += chunk
        viewController.updateResultState(.streaming(engineLabel: engineLabel, text: streamedTextBuffer))
    }

    private func cancelActiveTranslation() {
        activeTranslationID = UUID()
        translationTask?.cancel()
        translationTask = nil
        if case .loading = viewController.resultState {
            viewController.updateResultState(.idle)
        } else if case .streaming(let label, let text) = viewController.resultState {
            if text.isEmpty {
                viewController.updateResultState(.idle)
            } else {
                viewController.updateResultState(.completed(TranslationResult(
                    translatedText: text,
                    detectedSourceLanguage: viewController.detectedSourceLanguage,
                    targetLanguage: viewController.resolvedTargetLanguage,
                    engine: viewController.selectedEngine,
                    engineLabel: label
                )))
            }
        }
    }

    private func openSettingsFromPanel() {
        if !viewController.isPinned {
            hidePanel(restoreFocus: false)
        }
        onOpenSettings()
    }

    private func copyToPasteboard(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
