import AppKit

/// Card-based Translation settings view matching Pennyworth's native macOS Settings design.
/// Hotkey, engine, language pair, and toggles instant-apply immediately;
/// OpenAI-compatible endpoint fields commit cleanly via Save or Return and support live connection testing.
@MainActor final class TranslationSettingsView: NSView {
    private let hotKeyRecorder = HotKeyRecorderView(
        binding: TranslationSettings.defaultHotKey,
        allowsClearing: true,
        allowsModifierTap: true
    )

    private let permissionBadge = SettingsBadgeLabel(text: "", tone: .neutral)
    private let permissionStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let requestPermissionButton: NSButton
    private let openAccessibilityButton: NSButton
    private let refreshPermissionButton: NSButton

    private let enginePopup = NSPopUpButton()
    private let primaryLanguagePopup = NSPopUpButton()
    private let secondaryLanguagePopup = NSPopUpButton()
    private let systemDictionarySwitch = NSSwitch()
    private let rememberPositionSwitch = NSSwitch()

    private let baseURLField = NSTextField()
    private let apiKeyField = NSSecureTextField()
    private let clearAPIKeyButton: NSButton
    private let modelField = NSTextField()
    private let streamingSwitch = NSSwitch()
    private let temperatureSlider = NSSlider(value: 0.2, minValue: 0.0, maxValue: 1.0, target: nil, action: nil)
    private let temperatureBadge = SettingsBadgeLabel(text: "0.2", tone: .neutral, monospaced: true, minWidth: 44)
    private let systemPromptField = NSTextField()
    private let saveOpenAIButton: NSButton
    private let testConnectionButton: NSButton
    private let connectionStatusLabel = NSTextField(wrappingLabelWithString: "")

    private let secretStore: TranslationSecretStoring
    private var appliedSettings: TranslationSettings = .defaults
    private var hasStoredAPIKey = false
    private var testTask: Task<Void, Never>?

    var onRecordingStateChanged: ((Bool) -> Void)? {
        didSet { hotKeyRecorder.onRecordingStateChanged = onRecordingStateChanged }
    }
    var onRequestAccessibilityPermission: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Bool)?
    var onRefreshAccessibilityPermission: (() -> Void)?
    var onCommitSettings: ((TranslationSettings, (() throws -> Void)?) -> Result<Void, Error>)?
    var onTestOpenAIConnection: ((OpenAITranslationConfig, String?) async throws -> (output: String, latencyMs: Int))?

    init(secretStore: TranslationSecretStoring = KeychainTranslationSecretStore()) {
        self.secretStore = secretStore
        self.requestPermissionButton = SettingsStyle.makeButton(
            title: L10n.tr("mouse.permission.request"),
            primary: true,
            target: nil,
            action: nil
        )
        self.openAccessibilityButton = SettingsStyle.makeButton(
            title: L10n.tr("mouse.permission.open_settings"),
            primary: false,
            target: nil,
            action: nil
        )
        self.refreshPermissionButton = SettingsStyle.makeButton(
            title: L10n.tr("mouse.permission.refresh"),
            primary: false,
            target: nil,
            action: nil
        )
        self.clearAPIKeyButton = SettingsStyle.makeButton(
            title: L10n.tr("common.clear"),
            primary: false,
            target: nil,
            action: nil
        )
        self.saveOpenAIButton = SettingsStyle.makeButton(
            title: L10n.tr("translation.settings.save_llm"),
            primary: true,
            target: nil,
            action: nil
        )
        self.testConnectionButton = SettingsStyle.makeButton(
            title: L10n.tr("translation.settings.test_connection"),
            primary: false,
            target: nil,
            action: nil
        )
        super.init(frame: .zero)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func reload(_ settings: TranslationSettings, isAccessibilityTrusted: Bool) {
        appliedSettings = settings
        hasStoredAPIKey = ((try? secretStore.apiKey()) ?? nil)?.isEmpty == false
        applyUIValues(settings)
        updateAccessibilityStatus(isTrusted: isAccessibilityTrusted)
        connectionStatusLabel.stringValue = ""
    }

    func updateAccessibilityStatus(isTrusted: Bool) {
        if isTrusted {
            permissionBadge.update(text: "✓", tone: .success)
            permissionStatusLabel.stringValue = L10n.tr("translation.permission.status.granted")
        } else {
            permissionBadge.update(text: "!", tone: .warning)
            permissionStatusLabel.stringValue = L10n.tr("translation.permission.status.not_granted")
        }
        requestPermissionButton.isHidden = isTrusted
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false

        hotKeyRecorder.setAccessibilityLabel(L10n.tr("translation.settings.hotkey"))
        hotKeyRecorder.onChange = { [weak self] binding in
            guard let self else { return }
            let previous = self.appliedSettings.hotKey
            let next = self.appliedSettings.updating(hotKey: .some(binding))
            if case .failure = self.commit(next) {
                self.hotKeyRecorder.setBinding(previous)
            }
        }

        requestPermissionButton.target = self
        requestPermissionButton.action = #selector(requestPermissionClicked)
        openAccessibilityButton.target = self
        openAccessibilityButton.action = #selector(openAccessibilityClicked)
        refreshPermissionButton.target = self
        refreshPermissionButton.action = #selector(refreshPermissionClicked)

        enginePopup.addItems(withTitles: TranslationEngineKind.allCases.map(\.title))
        enginePopup.target = self
        enginePopup.action = #selector(preferenceChanged)
        enginePopup.setAccessibilityLabel(L10n.tr("translation.settings.engine"))
        enginePopup.widthAnchor.constraint(equalToConstant: 210).isActive = true

        let concreteTitles = TranslationLanguage.concreteCases.map(\.title)
        primaryLanguagePopup.addItems(withTitles: concreteTitles)
        primaryLanguagePopup.target = self
        primaryLanguagePopup.action = #selector(languagePreferenceChanged)
        primaryLanguagePopup.setAccessibilityLabel(L10n.tr("translation.settings.primary_language"))
        primaryLanguagePopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        secondaryLanguagePopup.addItems(withTitles: concreteTitles)
        secondaryLanguagePopup.target = self
        secondaryLanguagePopup.action = #selector(languagePreferenceChanged)
        secondaryLanguagePopup.setAccessibilityLabel(L10n.tr("translation.settings.secondary_language"))
        secondaryLanguagePopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        systemDictionarySwitch.controlSize = .small
        systemDictionarySwitch.target = self
        systemDictionarySwitch.action = #selector(preferenceChanged)
        systemDictionarySwitch.setAccessibilityLabel(L10n.tr("translation.settings.system_dictionary"))

        rememberPositionSwitch.controlSize = .small
        rememberPositionSwitch.target = self
        rememberPositionSwitch.action = #selector(preferenceChanged)
        rememberPositionSwitch.setAccessibilityLabel(L10n.tr("translation.settings.remember_position"))

        configureOpenAIControls()

        let triggerSection = SettingsSectionView(
            title: L10n.tr("translation.section.trigger"),
            rows: [
                SettingsRowView(
                    title: L10n.tr("translation.settings.hotkey"),
                    subtitle: L10n.tr("translation.settings.hotkey_subtitle"),
                    trailingViews: [hotKeyRecorder]
                ),
                buildAccessibilityRow(),
            ]
        )

        let preferencesSection = SettingsSectionView(
            title: L10n.tr("translation.section.preferences"),
            rows: [
                SettingsRowView(
                    title: L10n.tr("translation.settings.engine"),
                    subtitle: L10n.tr("translation.settings.engine_subtitle"),
                    trailingViews: [enginePopup]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.settings.primary_language"),
                    subtitle: L10n.tr("translation.settings.primary_language_subtitle"),
                    trailingViews: [primaryLanguagePopup]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.settings.secondary_language"),
                    subtitle: L10n.tr("translation.settings.secondary_language_subtitle"),
                    trailingViews: [secondaryLanguagePopup]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.settings.system_dictionary"),
                    subtitle: L10n.tr("translation.settings.system_dictionary_subtitle"),
                    trailingViews: [systemDictionarySwitch]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.settings.remember_position"),
                    subtitle: L10n.tr("translation.settings.remember_position_subtitle"),
                    trailingViews: [rememberPositionSwitch]
                ),
            ]
        )

        let llmSection = SettingsSectionView(
            title: L10n.tr("translation.section.llm"),
            rows: [
                SettingsRowView(
                    title: L10n.tr("translation.field.base_url"),
                    subtitle: L10n.tr("translation.field.base_url_subtitle"),
                    trailingViews: [baseURLField]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.field.api_key"),
                    subtitle: L10n.tr("translation.field.api_key_subtitle"),
                    trailingViews: [apiKeyField, clearAPIKeyButton]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.field.model"),
                    subtitle: L10n.tr("translation.field.model_subtitle"),
                    trailingViews: [modelField]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.field.streaming"),
                    subtitle: L10n.tr("translation.field.streaming_subtitle"),
                    trailingViews: [streamingSwitch]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.field.temperature"),
                    subtitle: L10n.tr("translation.field.temperature_subtitle"),
                    trailingViews: [makeTemperatureControl()]
                ),
                SettingsRowView(
                    title: L10n.tr("translation.field.system_prompt"),
                    subtitle: L10n.tr("translation.field.system_prompt_subtitle"),
                    trailingViews: [systemPromptField]
                ),
                buildOpenAIActionRow(),
            ],
            footer: L10n.tr("translation.settings.llm_note")
        )

        let stack = NSStackView(views: [triggerSection, preferencesSection, llmSection])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SettingsStyle.sectionSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            triggerSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
            preferencesSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
            llmSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    private func configureOpenAIControls() {
        for field in [baseURLField, apiKeyField, modelField, systemPromptField] {
            field.lineBreakMode = .byTruncatingMiddle
            field.translatesAutoresizingMaskIntoConstraints = false
            field.target = self
            field.action = #selector(saveOpenAIClicked)
        }
        baseURLField.placeholderString = OpenAITranslationConfig.defaultBaseURL
        baseURLField.setAccessibilityLabel(L10n.tr("translation.field.base_url"))
        baseURLField.widthAnchor.constraint(equalToConstant: 260).isActive = true

        apiKeyField.setAccessibilityLabel(L10n.tr("translation.field.api_key"))
        apiKeyField.widthAnchor.constraint(equalToConstant: 196).isActive = true

        clearAPIKeyButton.controlSize = .small
        clearAPIKeyButton.target = self
        clearAPIKeyButton.action = #selector(clearAPIKeyClicked)

        modelField.placeholderString = OpenAITranslationConfig.defaultModel
        modelField.setAccessibilityLabel(L10n.tr("translation.field.model"))
        modelField.widthAnchor.constraint(equalToConstant: 220).isActive = true

        streamingSwitch.controlSize = .small
        streamingSwitch.target = self
        streamingSwitch.action = #selector(openAIToggleChanged)
        streamingSwitch.setAccessibilityLabel(L10n.tr("translation.field.streaming"))

        temperatureSlider.numberOfTickMarks = 11
        temperatureSlider.allowsTickMarkValuesOnly = true
        temperatureSlider.isContinuous = true
        temperatureSlider.target = self
        temperatureSlider.action = #selector(temperatureChanged)
        temperatureSlider.setAccessibilityLabel(L10n.tr("translation.field.temperature"))
        temperatureSlider.widthAnchor.constraint(equalToConstant: 132).isActive = true

        systemPromptField.placeholderString = L10n.tr("translation.placeholder.system_prompt")
        systemPromptField.setAccessibilityLabel(L10n.tr("translation.field.system_prompt"))
        systemPromptField.widthAnchor.constraint(equalToConstant: 260).isActive = true

        saveOpenAIButton.target = self
        saveOpenAIButton.action = #selector(saveOpenAIClicked)

        testConnectionButton.target = self
        testConnectionButton.action = #selector(testConnectionClicked)

        connectionStatusLabel.font = SettingsStyle.footnoteFont
        connectionStatusLabel.textColor = SettingsStyle.secondaryText
    }

    private func makeTemperatureControl() -> NSView {
        let stack = NSStackView(views: [temperatureSlider, temperatureBadge])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func buildAccessibilityRow() -> NSView {
        permissionStatusLabel.font = SettingsStyle.rowSubtitleFont
        permissionStatusLabel.textColor = SettingsStyle.secondaryText
        permissionStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let topRow = NSStackView(views: [permissionBadge, permissionStatusLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8

        let buttons = NSStackView(views: [requestPermissionButton, openAccessibilityButton, refreshPermissionButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [topRow, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: SettingsStyle.rowHorizontalPadding),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -SettingsStyle.rowHorizontalPadding),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return container
    }

    private func buildOpenAIActionRow() -> NSView {
        let buttons = NSStackView(views: [saveOpenAIButton, testConnectionButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [buttons, connectionStatusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: SettingsStyle.rowHorizontalPadding),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -SettingsStyle.rowHorizontalPadding),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            connectionStatusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return container
    }

    private func applyUIValues(_ settings: TranslationSettings) {
        hotKeyRecorder.setBinding(settings.hotKey)
        enginePopup.selectItem(at: TranslationEngineKind.allCases.firstIndex(of: settings.engine) ?? 0)
        primaryLanguagePopup.selectItem(at: TranslationLanguage.concreteCases.firstIndex(of: settings.primaryLanguage) ?? 0)
        secondaryLanguagePopup.selectItem(at: TranslationLanguage.concreteCases.firstIndex(of: settings.secondaryLanguage) ?? 2)
        systemDictionarySwitch.state = settings.enableSystemDictionary ? .on : .off
        rememberPositionSwitch.state = settings.rememberWindowPosition ? .on : .off

        baseURLField.stringValue = settings.openAI.baseURL
        apiKeyField.stringValue = ""
        updateAPIKeyPlaceholder()
        modelField.stringValue = settings.openAI.model
        streamingSwitch.state = settings.openAI.streaming ? .on : .off
        temperatureSlider.doubleValue = snappedTemperature(settings.openAI.temperature)
        updateTemperatureBadge()
        systemPromptField.stringValue = settings.openAI.systemPrompt
    }

    private func updateAPIKeyPlaceholder() {
        apiKeyField.placeholderString = hasStoredAPIKey
            ? L10n.tr("translation.placeholder.api_key_saved")
            : L10n.tr("translation.placeholder.api_key")
        clearAPIKeyButton.isEnabled = hasStoredAPIKey
    }

    private func snappedTemperature(_ value: Double) -> Double {
        let clamped = min(max(value, 0.0), 1.0)
        return (clamped * 10.0).rounded() / 10.0
    }

    private func updateTemperatureBadge() {
        temperatureBadge.update(text: String(format: "%.1f", snappedTemperature(temperatureSlider.doubleValue)))
    }

    private func draftOpenAIConfig() -> OpenAITranslationConfig {
        OpenAITranslationConfig(
            baseURL: baseURLField.stringValue,
            model: modelField.stringValue,
            systemPrompt: systemPromptField.stringValue,
            temperature: snappedTemperature(temperatureSlider.doubleValue),
            streaming: streamingSwitch.state == .on
        ).trimmed
    }

    @discardableResult
    private func commit(_ next: TranslationSettings, afterApply: (() throws -> Void)? = nil) -> Result<Void, Error> {
        let result = onCommitSettings?(next, afterApply) ?? .success(())
        if case .success = result {
            appliedSettings = next
        }
        return result
    }

    // MARK: - Actions

    @objc private func requestPermissionClicked() {
        onRequestAccessibilityPermission?()
    }

    @objc private func openAccessibilityClicked() {
        _ = onOpenAccessibilitySettings?()
    }

    @objc private func refreshPermissionClicked() {
        onRefreshAccessibilityPermission?()
    }

    @objc private func preferenceChanged() {
        let engineIndex = max(0, min(TranslationEngineKind.allCases.count - 1, enginePopup.indexOfSelectedItem))
        let next = appliedSettings.updating(
            engine: TranslationEngineKind.allCases[engineIndex],
            enableSystemDictionary: systemDictionarySwitch.state == .on,
            rememberWindowPosition: rememberPositionSwitch.state == .on
        )
        if case .failure = commit(next) {
            applyUIValues(appliedSettings)
        }
    }

    @objc private func languagePreferenceChanged() {
        let concrete = TranslationLanguage.concreteCases
        let primaryIndex = max(0, min(concrete.count - 1, primaryLanguagePopup.indexOfSelectedItem))
        let secondaryIndex = max(0, min(concrete.count - 1, secondaryLanguagePopup.indexOfSelectedItem))
        let next = appliedSettings.updating(
            primaryLanguage: concrete[primaryIndex],
            secondaryLanguage: concrete[secondaryIndex]
        )
        if case .failure = commit(next) {
            applyUIValues(appliedSettings)
        }
    }

    @objc private func openAIToggleChanged() {
        let next = appliedSettings.updating(openAI: draftOpenAIConfig())
        if case .failure = commit(next) {
            applyUIValues(appliedSettings)
        }
    }

    @objc private func temperatureChanged() {
        temperatureSlider.doubleValue = snappedTemperature(temperatureSlider.doubleValue)
        updateTemperatureBadge()
        let next = appliedSettings.updating(openAI: draftOpenAIConfig())
        if case .failure = commit(next) {
            applyUIValues(appliedSettings)
        }
    }

    @objc private func clearAPIKeyClicked() {
        do {
            try secretStore.deleteAPIKey()
            hasStoredAPIKey = false
            apiKeyField.stringValue = ""
            updateAPIKeyPlaceholder()
            connectionStatusLabel.textColor = SettingsStyle.secondaryText
            connectionStatusLabel.stringValue = L10n.tr("translation.settings.api_key_cleared")
        } catch {
            connectionStatusLabel.textColor = .systemRed
            connectionStatusLabel.stringValue = error.localizedDescription
        }
    }

    @objc private func saveOpenAIClicked() {
        let openAIConfig = draftOpenAIConfig()
        let pendingKey = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = appliedSettings.updating(openAI: openAIConfig)

        let result = commit(next) { [secretStore] in
            if !pendingKey.isEmpty {
                try secretStore.setAPIKey(pendingKey)
            }
        }
        switch result {
        case .success:
            if !pendingKey.isEmpty {
                hasStoredAPIKey = true
                apiKeyField.stringValue = ""
                updateAPIKeyPlaceholder()
            }
            connectionStatusLabel.textColor = .systemGreen
            connectionStatusLabel.stringValue = L10n.tr("translation.settings.llm_saved")
        case .failure(let error):
            connectionStatusLabel.textColor = .systemRed
            connectionStatusLabel.stringValue = error.localizedDescription
        }
    }

    @objc private func testConnectionClicked() {
        let config = draftOpenAIConfig()
        let keyOverride = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let tester = onTestOpenAIConnection else { return }

        testTask?.cancel()
        testConnectionButton.isEnabled = false
        connectionStatusLabel.textColor = SettingsStyle.secondaryText
        connectionStatusLabel.stringValue = L10n.tr("translation.settings.testing")

        testTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await tester(config, keyOverride.isEmpty ? nil : keyOverride)
                guard !Task.isCancelled else { return }
                self.connectionStatusLabel.textColor = .systemGreen
                self.connectionStatusLabel.stringValue = L10n.format(
                    "translation.settings.test_succeeded",
                    result.latencyMs,
                    result.output
                )
            } catch is CancellationError {
                return
            } catch {
                self.connectionStatusLabel.textColor = .systemRed
                self.connectionStatusLabel.stringValue = error.localizedDescription
            }
            self.testConnectionButton.isEnabled = true
        }
    }
}
