import AppKit

/// Clean Bob / Easydict-inspired floating translation view:
/// - Top bar: Pin on left
/// - Soft gray source card: editable text + inline footer (speak, copy, "识别为 英语" pill, circular clear)
/// - Centered pill language bar: "▾ 自动检测 🇺🇸" ⇄ "▾ 自动选择 🇨🇳"
/// - Collapsible service result card: service icon + switcher + collapse chevron, bold word headline,
///   main translation, styled `adj.`/`n.` part-of-speech list, and bottom speak/copy/web-link bar
/// - Optional collapsible macOS System Dictionary card for word lookups
@MainActor final class TranslationViewController: NSViewController {
    enum ResultDisplayState: Equatable {
        case idle
        case loading(engineLabel: String)
        case streaming(engineLabel: String, text: String)
        case completed(TranslationResult)
        case failed(message: String, missingAPIKey: Bool)
    }

    // MARK: - Callbacks

    var onTranslateRequested: ((String, TranslationLanguage, TranslationLanguage, TranslationEngineKind) -> Void)?
    var onCancelTranslation: (() -> Void)?
    var onPinChanged: ((Bool) -> Void)?
    var onEngineChanged: ((TranslationEngineKind) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onOpenInBrowser: ((String, TranslationLanguage, TranslationLanguage) -> Void)?
    var onSpeakRequested: ((String, TranslationLanguage, String) -> Void)?
    var onCopyText: ((String) -> Void)?
    var onDismissByEscape: (() -> Void)?
    var onCloseButton: (() -> Void)?

    // MARK: - State

    private(set) var isPinned = false
    private(set) var selectedEngine: TranslationEngineKind = .googleWeb
    private(set) var sourceLanguage: TranslationLanguage = .auto
    private(set) var targetLanguage: TranslationLanguage = .auto
    private(set) var detectedSourceLanguage: TranslationLanguage?
    private(set) var resolvedTargetLanguage: TranslationLanguage = .zhHans
    private(set) var resultState: ResultDisplayState = .idle
    private(set) var dictionaryEntry: SystemDictionaryEntry?
    private(set) var isResultCollapsed = false
    private(set) var isDictionaryCollapsed = false
    private var primaryLanguage: TranslationLanguage = .zhHans
    private var secondaryLanguage: TranslationLanguage = .en
    private var openAIModelName: String = OpenAITranslationConfig.defaultModel

    // MARK: - Controls

    private let pinButton = TranslationIconButton(
        symbolName: "pin",
        activeSymbolName: "pin.fill",
        accessibilityLabel: L10n.tr("translation.action.pin"),
        size: 26,
        pointSize: 13.5
    )

    private let sourceCard = TranslationCardContainerView(tone: .softBlock)
    private let sourceScrollView = NSScrollView()
    let sourceTextView = TranslationSourceTextView()
    private let sourceSpeakButton = TranslationIconButton(
        symbolName: "speaker.wave.2",
        activeSymbolName: "speaker.wave.2.fill",
        accessibilityLabel: L10n.tr("translation.action.speak_source"),
        size: 24,
        pointSize: 13,
        tintColor: .labelColor
    )
    private let sourceCopyButton = TranslationIconButton(
        symbolName: "doc.on.doc",
        accessibilityLabel: L10n.tr("translation.action.copy_source"),
        size: 24,
        pointSize: 12.5,
        tintColor: .labelColor
    )
    private let detectedPill = DetectedLanguagePillView()
    private let sourceClearButton = TranslationIconButton(
        symbolName: "xmark.circle.fill",
        accessibilityLabel: L10n.tr("translation.action.clear"),
        size: 22,
        pointSize: 14,
        tintColor: .tertiaryLabelColor
    )

    private let languageBarCard = TranslationCardContainerView(tone: .softBlock)
    private let sourceLanguagePopup = NSPopUpButton()
    private let swapLanguageButton = TranslationIconButton(
        symbolName: "arrow.left.arrow.right",
        accessibilityLabel: L10n.tr("translation.action.swap_languages"),
        size: 26,
        pointSize: 12.5,
        tintColor: .labelColor
    )
    private let targetLanguagePopup = NSPopUpButton()

    private let accessibilityBanner = NSView()
    private let accessibilityLabel = NSTextField(wrappingLabelWithString: L10n.tr("translation.permission.banner"))
    private let accessibilityOpenButton = NSButton()

    private let resultsScrollView = NSScrollView()
    private let resultsDocumentView = SettingsFlippedView()
    private let resultsStack = NSStackView()

    // Main service result card
    private let resultCard = TranslationCardContainerView(tone: .resultCard)
    private let resultHeaderStrip = TranslationCardContainerView(tone: .headerStrip, cornerRadius: 0)
    private let serviceBadgeIcon = TranslationBadgeIconView(
        symbolName: "character.bubble.fill",
        backgroundColor: NSColor(calibratedRed: 0.259, green: 0.522, blue: 0.957, alpha: 1.0),
        size: 19,
        pointSize: 10.5
    )
    private let enginePopup = NSPopUpButton()
    private let resultSpinner = NSProgressIndicator()
    private let resultStopButton = TranslationIconButton(
        symbolName: "stop.circle",
        accessibilityLabel: L10n.tr("translation.action.stop"),
        size: 22,
        pointSize: 12
    )
    private let resultCollapseButton = TranslationIconButton(
        symbolName: "chevron.down",
        accessibilityLabel: L10n.tr("translation.action.toggle_collapse"),
        size: 24,
        pointSize: 12,
        tintColor: .labelColor
    )

    private let resultBodyContainer = NSStackView()
    private let wordHeadlineLabel = NSTextField(labelWithString: "")
    private let phoneticLabel = NSTextField(labelWithString: "")
    let resultTextView = NSTextView()
    private let resultTextHeightConstraint: NSLayoutConstraint
    private let dictPartsLabel = NSTextField(wrappingLabelWithString: "")
    private let errorActionRow = NSStackView()
    private let retryButton = NSButton()
    private let openInBrowserErrorButton = NSButton()
    private let openAPIKeySettingsButton = NSButton()
    private let resultActionRow = NSStackView()
    private let resultSpeakButton = TranslationIconButton(
        symbolName: "speaker.wave.2",
        activeSymbolName: "speaker.wave.2.fill",
        accessibilityLabel: L10n.tr("translation.action.speak_target"),
        size: 24,
        pointSize: 13,
        tintColor: .labelColor
    )
    private let resultCopyButton = TranslationIconButton(
        symbolName: "doc.on.doc",
        accessibilityLabel: L10n.tr("translation.action.copy_target"),
        size: 24,
        pointSize: 12.5,
        tintColor: .labelColor
    )
    private let resultLinkButton = TranslationIconButton(
        symbolName: "link",
        accessibilityLabel: L10n.tr("translation.action.open_in_browser"),
        size: 24,
        pointSize: 12.5,
        tintColor: .labelColor
    )

    // System dictionary collapsible card
    private let dictionaryCard = TranslationCardContainerView(tone: .resultCard)
    private let dictionaryHeaderStrip = TranslationCardContainerView(tone: .headerStrip, cornerRadius: 0)
    private let dictionaryBadgeIcon = TranslationBadgeIconView(
        symbolName: "book.closed.fill",
        backgroundColor: NSColor(calibratedRed: 0.651, green: 0.278, blue: 0.255, alpha: 1.0),
        size: 19,
        pointSize: 10
    )
    private let dictionaryTitleLabel = NSTextField(labelWithString: L10n.tr("translation.section.system_dictionary"))
    private let dictionaryCollapseButton = TranslationIconButton(
        symbolName: "chevron.down",
        accessibilityLabel: L10n.tr("translation.action.toggle_collapse"),
        size: 24,
        pointSize: 12,
        tintColor: .labelColor
    )
    private let dictionaryBodyWrapper = NSView()
    private let dictionaryBodyLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        self.resultTextHeightConstraint = resultTextView.heightAnchor.constraint(greaterThanOrEqualToConstant: 24)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - View Construction

    override func loadView() {
        let root = TranslationRootSurfaceView(frame: NSRect(origin: .zero, size: TranslationPanel.defaultSize))
        view = root

        let headerBar = buildHeaderBar()
        configureSourceCard()
        configureLanguageBar()
        configureAccessibilityBanner()
        configureResultCards()

        let bodyStack = NSStackView(views: [
            sourceCard,
            languageBarCard,
            accessibilityBanner,
            resultsScrollView,
        ])
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 10
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        [headerBar, bodyStack].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            headerBar.heightAnchor.constraint(equalToConstant: 28),

            bodyStack.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 6),
            bodyStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            bodyStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            bodyStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),

            sourceCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            languageBarCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            accessibilityBanner.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            resultsScrollView.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            resultsScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])

        renderResultState()
        renderDictionaryEntry()
        updateSourceFooterVisibility()
    }

    private func buildHeaderBar() -> NSView {
        pinButton.target = self
        pinButton.action = #selector(togglePinClicked)
        pinButton.setAccessibilityIdentifier("translation.pin")

        let bar = NSView()
        bar.setAccessibilityIdentifier("translation.header")
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(pinButton)
        NSLayoutConstraint.activate([
            pinButton.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            pinButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        return bar
    }

    private func configureSourceCard() {
        sourceTextView.isEditable = true
        sourceTextView.isSelectable = true
        sourceTextView.isRichText = false
        sourceTextView.importsGraphics = false
        sourceTextView.allowsUndo = true
        sourceTextView.drawsBackground = false
        sourceTextView.font = .systemFont(ofSize: 14.5, weight: .regular)
        sourceTextView.textColor = .labelColor
        sourceTextView.insertionPointColor = PennyworthTheme.accentPrimary
        sourceTextView.textContainerInset = NSSize(width: 2, height: 6)
        sourceTextView.isVerticallyResizable = true
        sourceTextView.isHorizontallyResizable = false
        sourceTextView.autoresizingMask = [.width]
        sourceTextView.textContainer?.widthTracksTextView = true
        sourceTextView.placeholderText = L10n.tr("translation.input.placeholder")
        sourceTextView.setAccessibilityLabel(L10n.tr("translation.input.accessibility"))
        sourceTextView.setAccessibilityIdentifier("translation.source")
        sourceTextView.onSubmit = { [weak self] in self?.submitTranslation() }
        sourceTextView.onEscape = { [weak self] in self?.onDismissByEscape?() }
        sourceTextView.onTextEdited = { [weak self] _ in self?.updateSourceFooterVisibility() }

        sourceScrollView.documentView = sourceTextView
        sourceScrollView.drawsBackground = false
        sourceScrollView.hasVerticalScroller = true
        sourceScrollView.autohidesScrollers = true
        sourceScrollView.borderType = .noBorder
        sourceScrollView.translatesAutoresizingMaskIntoConstraints = false

        sourceSpeakButton.target = self
        sourceSpeakButton.action = #selector(speakSourceClicked)
        sourceCopyButton.target = self
        sourceCopyButton.action = #selector(copySourceClicked)
        sourceClearButton.target = self
        sourceClearButton.action = #selector(clearSourceClicked)

        let leftStack = NSStackView(views: [sourceSpeakButton, sourceCopyButton, detectedPill])
        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 6
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        let footerBar = NSView()
        footerBar.translatesAutoresizingMaskIntoConstraints = false
        footerBar.addSubview(leftStack)
        footerBar.addSubview(sourceClearButton)

        sourceCard.addSubview(sourceScrollView)
        sourceCard.addSubview(footerBar)

        NSLayoutConstraint.activate([
            sourceScrollView.topAnchor.constraint(equalTo: sourceCard.topAnchor, constant: 6),
            sourceScrollView.leadingAnchor.constraint(equalTo: sourceCard.leadingAnchor, constant: 10),
            sourceScrollView.trailingAnchor.constraint(equalTo: sourceCard.trailingAnchor, constant: -10),
            sourceScrollView.heightAnchor.constraint(equalToConstant: 72),

            footerBar.topAnchor.constraint(equalTo: sourceScrollView.bottomAnchor, constant: 4),
            footerBar.leadingAnchor.constraint(equalTo: sourceCard.leadingAnchor, constant: 10),
            footerBar.trailingAnchor.constraint(equalTo: sourceCard.trailingAnchor, constant: -10),
            footerBar.bottomAnchor.constraint(equalTo: sourceCard.bottomAnchor, constant: -8),
            footerBar.heightAnchor.constraint(equalToConstant: 24),

            leftStack.leadingAnchor.constraint(equalTo: footerBar.leadingAnchor),
            leftStack.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            sourceClearButton.trailingAnchor.constraint(equalTo: footerBar.trailingAnchor),
            sourceClearButton.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: sourceClearButton.leadingAnchor, constant: -8),
        ])
    }

    private func configureLanguageBar() {
        for popup in [sourceLanguagePopup, targetLanguagePopup] {
            popup.isBordered = false
            (popup.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            popup.font = .systemFont(ofSize: 13, weight: .regular)
            popup.alignment = .center
            popup.translatesAutoresizingMaskIntoConstraints = false
        }
        sourceLanguagePopup.target = self
        sourceLanguagePopup.action = #selector(sourceLanguageChanged)
        sourceLanguagePopup.setAccessibilityLabel(L10n.tr("translation.lang.source_accessibility"))

        targetLanguagePopup.target = self
        targetLanguagePopup.action = #selector(targetLanguageChanged)
        targetLanguagePopup.setAccessibilityLabel(L10n.tr("translation.lang.target_accessibility"))

        swapLanguageButton.target = self
        swapLanguageButton.action = #selector(swapLanguagesClicked)

        rebuildLanguagePopups()

        languageBarCard.addSubview(sourceLanguagePopup)
        languageBarCard.addSubview(swapLanguageButton)
        languageBarCard.addSubview(targetLanguagePopup)

        NSLayoutConstraint.activate([
            languageBarCard.heightAnchor.constraint(equalToConstant: 36),
            swapLanguageButton.centerXAnchor.constraint(equalTo: languageBarCard.centerXAnchor),
            swapLanguageButton.centerYAnchor.constraint(equalTo: languageBarCard.centerYAnchor),

            sourceLanguagePopup.leadingAnchor.constraint(equalTo: languageBarCard.leadingAnchor, constant: 8),
            sourceLanguagePopup.trailingAnchor.constraint(equalTo: swapLanguageButton.leadingAnchor, constant: -4),
            sourceLanguagePopup.centerYAnchor.constraint(equalTo: languageBarCard.centerYAnchor),

            targetLanguagePopup.leadingAnchor.constraint(equalTo: swapLanguageButton.trailingAnchor, constant: 4),
            targetLanguagePopup.trailingAnchor.constraint(equalTo: languageBarCard.trailingAnchor, constant: -8),
            targetLanguagePopup.centerYAnchor.constraint(equalTo: languageBarCard.centerYAnchor),
        ])
    }

    private func configureAccessibilityBanner() {
        accessibilityBanner.wantsLayer = true
        accessibilityBanner.layer?.cornerRadius = 8
        accessibilityBanner.layer?.borderWidth = 1
        accessibilityBanner.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.12).cgColor
        accessibilityBanner.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.32).cgColor
        accessibilityBanner.translatesAutoresizingMaskIntoConstraints = false
        accessibilityBanner.isHidden = true

        accessibilityLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        accessibilityLabel.textColor = .labelColor
        accessibilityLabel.translatesAutoresizingMaskIntoConstraints = false
        accessibilityLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        accessibilityOpenButton.title = L10n.tr("translation.permission.open_settings")
        accessibilityOpenButton.bezelStyle = .rounded
        accessibilityOpenButton.controlSize = .small
        accessibilityOpenButton.target = self
        accessibilityOpenButton.action = #selector(openAccessibilityClicked)
        accessibilityOpenButton.translatesAutoresizingMaskIntoConstraints = false
        accessibilityOpenButton.setContentHuggingPriority(.required, for: .horizontal)

        accessibilityBanner.addSubview(accessibilityLabel)
        accessibilityBanner.addSubview(accessibilityOpenButton)
        NSLayoutConstraint.activate([
            accessibilityLabel.leadingAnchor.constraint(equalTo: accessibilityBanner.leadingAnchor, constant: 10),
            accessibilityLabel.topAnchor.constraint(equalTo: accessibilityBanner.topAnchor, constant: 7),
            accessibilityLabel.bottomAnchor.constraint(equalTo: accessibilityBanner.bottomAnchor, constant: -7),
            accessibilityOpenButton.leadingAnchor.constraint(equalTo: accessibilityLabel.trailingAnchor, constant: 8),
            accessibilityOpenButton.trailingAnchor.constraint(equalTo: accessibilityBanner.trailingAnchor, constant: -8),
            accessibilityOpenButton.centerYAnchor.constraint(equalTo: accessibilityBanner.centerYAnchor),
        ])
    }

    private func configureResultCards() {
        // Result card header strip ("Google 翻译  ⌄")
        enginePopup.isBordered = false
        enginePopup.font = .systemFont(ofSize: 13.5, weight: .medium)
        enginePopup.target = self
        enginePopup.action = #selector(engineChanged)
        enginePopup.setAccessibilityLabel(L10n.tr("translation.settings.engine"))
        enginePopup.setAccessibilityIdentifier("translation.engine")
        rebuildEnginePopupItems()

        resultSpinner.style = .spinning
        resultSpinner.controlSize = .small
        resultSpinner.isDisplayedWhenStopped = false
        resultSpinner.translatesAutoresizingMaskIntoConstraints = false

        resultStopButton.target = self
        resultStopButton.action = #selector(stopTranslationClicked)
        resultStopButton.isHidden = true

        resultCollapseButton.target = self
        resultCollapseButton.action = #selector(toggleResultCollapseClicked)
        resultCollapseButton.setAccessibilityIdentifier("translation.result.collapse")

        let headerLeft = NSStackView(views: [serviceBadgeIcon, enginePopup, resultSpinner, resultStopButton])
        headerLeft.orientation = .horizontal
        headerLeft.alignment = .centerY
        headerLeft.spacing = 6
        headerLeft.translatesAutoresizingMaskIntoConstraints = false

        resultHeaderStrip.addSubview(headerLeft)
        resultHeaderStrip.addSubview(resultCollapseButton)
        NSLayoutConstraint.activate([
            resultHeaderStrip.heightAnchor.constraint(equalToConstant: 36),
            headerLeft.leadingAnchor.constraint(equalTo: resultHeaderStrip.leadingAnchor, constant: 12),
            headerLeft.centerYAnchor.constraint(equalTo: resultHeaderStrip.centerYAnchor),
            resultCollapseButton.trailingAnchor.constraint(equalTo: resultHeaderStrip.trailingAnchor, constant: -8),
            resultCollapseButton.centerYAnchor.constraint(equalTo: resultHeaderStrip.centerYAnchor),
            headerLeft.trailingAnchor.constraint(lessThanOrEqualTo: resultCollapseButton.leadingAnchor, constant: -6),
        ])

        // Result card body
        wordHeadlineLabel.font = .systemFont(ofSize: 23, weight: .bold)
        wordHeadlineLabel.textColor = .labelColor
        wordHeadlineLabel.isSelectable = true
        wordHeadlineLabel.lineBreakMode = .byTruncatingTail
        wordHeadlineLabel.isHidden = true
        wordHeadlineLabel.setAccessibilityIdentifier("translation.word_headline")

        phoneticLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        phoneticLabel.textColor = .secondaryLabelColor
        phoneticLabel.isSelectable = true
        phoneticLabel.isHidden = true

        resultTextView.isEditable = false
        resultTextView.isSelectable = true
        resultTextView.drawsBackground = false
        resultTextView.font = .systemFont(ofSize: 14.5, weight: .regular)
        resultTextView.textColor = .labelColor
        resultTextView.textContainerInset = NSSize(width: 0, height: 1)
        resultTextView.textContainer?.lineFragmentPadding = 0
        resultTextView.isVerticallyResizable = true
        resultTextView.isHorizontallyResizable = false
        resultTextView.textContainer?.widthTracksTextView = true
        resultTextView.translatesAutoresizingMaskIntoConstraints = false
        resultTextView.setAccessibilityLabel(L10n.tr("translation.result.accessibility"))
        resultTextView.setAccessibilityIdentifier("translation.result")

        dictPartsLabel.isSelectable = true
        dictPartsLabel.isHidden = true
        dictPartsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        retryButton.title = L10n.tr("translation.action.retry")
        retryButton.bezelStyle = .rounded
        retryButton.controlSize = .small
        retryButton.target = self
        retryButton.action = #selector(retryTranslationClicked)

        openInBrowserErrorButton.title = L10n.tr("translation.action.open_in_browser_short")
        openInBrowserErrorButton.bezelStyle = .rounded
        openInBrowserErrorButton.controlSize = .small
        openInBrowserErrorButton.target = self
        openInBrowserErrorButton.action = #selector(openBrowserClicked)
        openInBrowserErrorButton.setAccessibilityIdentifier("translation.error.open_in_browser")

        openAPIKeySettingsButton.title = L10n.tr("translation.action.configure_api_key")
        openAPIKeySettingsButton.bezelStyle = .rounded
        openAPIKeySettingsButton.controlSize = .small
        openAPIKeySettingsButton.bezelColor = PennyworthTheme.accentPrimary
        openAPIKeySettingsButton.target = self
        openAPIKeySettingsButton.action = #selector(settingsClicked)

        errorActionRow.orientation = .horizontal
        errorActionRow.alignment = .centerY
        errorActionRow.spacing = 8
        errorActionRow.addArrangedSubview(retryButton)
        errorActionRow.addArrangedSubview(openInBrowserErrorButton)
        errorActionRow.addArrangedSubview(openAPIKeySettingsButton)
        errorActionRow.isHidden = true

        resultSpeakButton.target = self
        resultSpeakButton.action = #selector(speakTargetClicked)
        resultCopyButton.target = self
        resultCopyButton.action = #selector(copyTargetClicked)
        resultCopyButton.setAccessibilityIdentifier("translation.copy_result")
        resultLinkButton.target = self
        resultLinkButton.action = #selector(openBrowserClicked)

        resultActionRow.orientation = .horizontal
        resultActionRow.alignment = .centerY
        resultActionRow.spacing = 6
        resultActionRow.addArrangedSubview(resultSpeakButton)
        resultActionRow.addArrangedSubview(resultCopyButton)
        resultActionRow.addArrangedSubview(resultLinkButton)

        resultBodyContainer.orientation = .vertical
        resultBodyContainer.alignment = .leading
        resultBodyContainer.spacing = 8
        resultBodyContainer.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 10, right: 14)
        resultBodyContainer.translatesAutoresizingMaskIntoConstraints = false
        for item in [wordHeadlineLabel, phoneticLabel, resultTextView, dictPartsLabel, errorActionRow, resultActionRow] {
            resultBodyContainer.addArrangedSubview(item)
        }
        resultBodyContainer.setCustomSpacing(4, after: wordHeadlineLabel)
        resultBodyContainer.setCustomSpacing(10, after: dictPartsLabel)

        let resultCardStack = NSStackView(views: [resultHeaderStrip, resultBodyContainer])
        resultCardStack.orientation = .vertical
        resultCardStack.alignment = .leading
        resultCardStack.spacing = 0
        resultCardStack.translatesAutoresizingMaskIntoConstraints = false
        resultCard.addSubview(resultCardStack)

        NSLayoutConstraint.activate([
            resultCardStack.topAnchor.constraint(equalTo: resultCard.topAnchor),
            resultCardStack.leadingAnchor.constraint(equalTo: resultCard.leadingAnchor),
            resultCardStack.trailingAnchor.constraint(equalTo: resultCard.trailingAnchor),
            resultCardStack.bottomAnchor.constraint(equalTo: resultCard.bottomAnchor),
            resultHeaderStrip.widthAnchor.constraint(equalTo: resultCardStack.widthAnchor),
            resultBodyContainer.widthAnchor.constraint(equalTo: resultCardStack.widthAnchor),
            resultTextView.widthAnchor.constraint(equalTo: resultBodyContainer.widthAnchor, constant: -28),
            dictPartsLabel.widthAnchor.constraint(equalTo: resultBodyContainer.widthAnchor, constant: -28),
            resultTextHeightConstraint,
        ])

        // System dictionary collapsible card
        dictionaryTitleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        dictionaryTitleLabel.textColor = .labelColor
        dictionaryCollapseButton.target = self
        dictionaryCollapseButton.action = #selector(toggleDictionaryCollapseClicked)

        let dictHeaderLeft = NSStackView(views: [dictionaryBadgeIcon, dictionaryTitleLabel])
        dictHeaderLeft.orientation = .horizontal
        dictHeaderLeft.alignment = .centerY
        dictHeaderLeft.spacing = 8
        dictHeaderLeft.translatesAutoresizingMaskIntoConstraints = false

        dictionaryHeaderStrip.addSubview(dictHeaderLeft)
        dictionaryHeaderStrip.addSubview(dictionaryCollapseButton)
        NSLayoutConstraint.activate([
            dictionaryHeaderStrip.heightAnchor.constraint(equalToConstant: 34),
            dictHeaderLeft.leadingAnchor.constraint(equalTo: dictionaryHeaderStrip.leadingAnchor, constant: 12),
            dictHeaderLeft.centerYAnchor.constraint(equalTo: dictionaryHeaderStrip.centerYAnchor),
            dictionaryCollapseButton.trailingAnchor.constraint(equalTo: dictionaryHeaderStrip.trailingAnchor, constant: -8),
            dictionaryCollapseButton.centerYAnchor.constraint(equalTo: dictionaryHeaderStrip.centerYAnchor),
            dictHeaderLeft.trailingAnchor.constraint(lessThanOrEqualTo: dictionaryCollapseButton.leadingAnchor, constant: -6),
        ])

        dictionaryBodyLabel.font = .systemFont(ofSize: 13, weight: .regular)
        dictionaryBodyLabel.textColor = .labelColor
        dictionaryBodyLabel.isSelectable = true
        dictionaryBodyLabel.translatesAutoresizingMaskIntoConstraints = false
        dictionaryBodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        dictionaryBodyWrapper.translatesAutoresizingMaskIntoConstraints = false
        dictionaryBodyWrapper.addSubview(dictionaryBodyLabel)
        NSLayoutConstraint.activate([
            dictionaryBodyLabel.topAnchor.constraint(equalTo: dictionaryBodyWrapper.topAnchor, constant: 10),
            dictionaryBodyLabel.leadingAnchor.constraint(equalTo: dictionaryBodyWrapper.leadingAnchor, constant: 14),
            dictionaryBodyLabel.trailingAnchor.constraint(equalTo: dictionaryBodyWrapper.trailingAnchor, constant: -14),
            dictionaryBodyLabel.bottomAnchor.constraint(equalTo: dictionaryBodyWrapper.bottomAnchor, constant: -12),
        ])

        let dictCardStack = NSStackView(views: [dictionaryHeaderStrip, dictionaryBodyWrapper])
        dictCardStack.orientation = .vertical
        dictCardStack.alignment = .leading
        dictCardStack.spacing = 0
        dictCardStack.translatesAutoresizingMaskIntoConstraints = false
        dictionaryCard.addSubview(dictCardStack)
        dictionaryCard.isHidden = true
        NSLayoutConstraint.activate([
            dictCardStack.topAnchor.constraint(equalTo: dictionaryCard.topAnchor),
            dictCardStack.leadingAnchor.constraint(equalTo: dictionaryCard.leadingAnchor),
            dictCardStack.trailingAnchor.constraint(equalTo: dictionaryCard.trailingAnchor),
            dictCardStack.bottomAnchor.constraint(equalTo: dictionaryCard.bottomAnchor),
            dictionaryHeaderStrip.widthAnchor.constraint(equalTo: dictCardStack.widthAnchor),
            dictionaryBodyWrapper.widthAnchor.constraint(equalTo: dictCardStack.widthAnchor),
        ])

        resultsStack.orientation = .vertical
        resultsStack.alignment = .leading
        resultsStack.spacing = 10
        resultsStack.translatesAutoresizingMaskIntoConstraints = false
        resultsStack.addArrangedSubview(resultCard)
        resultsStack.addArrangedSubview(dictionaryCard)

        resultsDocumentView.translatesAutoresizingMaskIntoConstraints = false
        resultsDocumentView.addSubview(resultsStack)
        resultsScrollView.documentView = resultsDocumentView
        resultsScrollView.drawsBackground = false
        resultsScrollView.hasVerticalScroller = true
        resultsScrollView.autohidesScrollers = true
        resultsScrollView.borderType = .noBorder
        resultsScrollView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            resultsDocumentView.leadingAnchor.constraint(equalTo: resultsScrollView.contentView.leadingAnchor),
            resultsDocumentView.trailingAnchor.constraint(equalTo: resultsScrollView.contentView.trailingAnchor),
            resultsDocumentView.topAnchor.constraint(equalTo: resultsScrollView.contentView.topAnchor),
            resultsStack.topAnchor.constraint(equalTo: resultsDocumentView.topAnchor),
            resultsStack.leadingAnchor.constraint(equalTo: resultsDocumentView.leadingAnchor),
            resultsStack.trailingAnchor.constraint(equalTo: resultsDocumentView.trailingAnchor),
            resultsStack.bottomAnchor.constraint(equalTo: resultsDocumentView.bottomAnchor),
            resultCard.widthAnchor.constraint(equalTo: resultsStack.widthAnchor),
            dictionaryCard.widthAnchor.constraint(equalTo: resultsStack.widthAnchor),
        ])
    }

    // MARK: - Public Presentation API

    func applySettings(_ settings: TranslationSettings) {
        _ = view
        selectedEngine = settings.engine
        primaryLanguage = settings.primaryLanguage
        secondaryLanguage = settings.secondaryLanguage
        openAIModelName = settings.openAI.trimmed.model.isEmpty
            ? OpenAITranslationConfig.defaultModel
            : settings.openAI.trimmed.model
        rebuildEnginePopupItems()
        updateServiceIcon()
        rebuildLanguagePopups()
    }

    func setSourceText(_ text: String, focusInput: Bool) {
        _ = view
        sourceTextView.string = text
        sourceTextView.needsDisplay = true
        updateSourceFooterVisibility()
        if focusInput {
            view.window?.makeFirstResponder(sourceTextView)
            sourceTextView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
    }

    func setAccessibilityWarningVisible(_ visible: Bool) {
        _ = view
        accessibilityBanner.isHidden = !visible
    }

    func updateResolvedLanguages(detectedSource: TranslationLanguage?, effectiveTarget: TranslationLanguage) {
        _ = view
        detectedSourceLanguage = detectedSource
        resolvedTargetLanguage = effectiveTarget
        detectedPill.update(detectedLanguage: detectedSource)
        rebuildLanguagePopups()
    }

    func updateResultState(_ state: ResultDisplayState) {
        _ = view
        resultState = state
        renderResultState()
    }

    func updateDictionaryEntry(_ entry: SystemDictionaryEntry?) {
        _ = view
        dictionaryEntry = entry
        renderDictionaryEntry()
    }

    func updateSpeakingTag(_ tag: String?) {
        _ = view
        sourceSpeakButton.setActive(tag == "source")
        resultSpeakButton.setActive(tag == "target")
    }

    func setPinned(_ pinned: Bool) {
        _ = view
        isPinned = pinned
        pinButton.setActive(pinned)
        onPinChanged?(pinned)
    }

    func copyCurrentTranslation() {
        guard let text = currentTranslatedText, !text.isEmpty else { return }
        onCopyText?(text)
        resultCopyButton.flashTemporarySymbol("checkmark")
    }

    var currentTranslatedText: String? {
        switch resultState {
        case .completed(let result): return result.translatedText
        case .streaming(_, let text): return text.isEmpty ? nil : text
        default: return nil
        }
    }

    // MARK: - Rendering

    private func updateSourceFooterVisibility() {
        let hasText = !sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        sourceClearButton.isHidden = !hasText
        sourceSpeakButton.isEnabled = hasText
        sourceCopyButton.isEnabled = hasText
        if !hasText {
            detectedPill.update(detectedLanguage: nil)
        }
    }

    private func rebuildEnginePopupItems() {
        enginePopup.removeAllItems()
        for engine in TranslationEngineKind.allCases {
            switch engine {
            case .googleWeb:
                enginePopup.addItem(withTitle: L10n.tr("translation.engine.card_google"))
            case .openAICompatible:
                enginePopup.addItem(withTitle: L10n.format("translation.engine.card_llm", openAIModelName))
            }
        }
        if let index = TranslationEngineKind.allCases.firstIndex(of: selectedEngine) {
            enginePopup.selectItem(at: index)
        }
    }

    private func updateServiceIcon() {
        switch selectedEngine {
        case .googleWeb:
            serviceBadgeIcon.update(
                symbolName: "character.bubble.fill",
                backgroundColor: NSColor(calibratedRed: 0.259, green: 0.522, blue: 0.957, alpha: 1.0),
                pointSize: 10.5
            )
        case .openAICompatible:
            serviceBadgeIcon.update(
                symbolName: "sparkles",
                backgroundColor: NSColor(calibratedRed: 0.455, green: 0.345, blue: 0.898, alpha: 1.0),
                pointSize: 10.5
            )
        }
    }

    private func rebuildLanguagePopups() {
        let options = TranslationLanguage.allCases
        sourceLanguagePopup.removeAllItems()
        for lang in options {
            if lang == .auto {
                let flag = detectedSourceLanguage.map { " \($0.flagEmoji)" } ?? ""
                sourceLanguagePopup.addItem(withTitle: "▾ \(lang.title)\(flag)")
            } else {
                sourceLanguagePopup.addItem(withTitle: "▾ \(lang.title) \(lang.flagEmoji)")
            }
        }
        if let srcIdx = options.firstIndex(of: sourceLanguage) {
            sourceLanguagePopup.selectItem(at: srcIdx)
        }

        targetLanguagePopup.removeAllItems()
        for lang in options {
            if lang == .auto {
                let targetTitle = L10n.tr("translation.lang.auto_select")
                targetLanguagePopup.addItem(withTitle: "▾ \(targetTitle) \(resolvedTargetLanguage.flagEmoji)")
            } else {
                targetLanguagePopup.addItem(withTitle: "▾ \(lang.title) \(lang.flagEmoji)")
            }
        }
        if let dstIdx = options.firstIndex(of: targetLanguage) {
            targetLanguagePopup.selectItem(at: dstIdx)
        }
    }

    private func renderResultState() {
        updateServiceIcon()
        resultBodyContainer.isHidden = isResultCollapsed
        resultCollapseButton.setSymbol(isResultCollapsed ? "chevron.right" : "chevron.down")

        switch resultState {
        case .idle:
            resultSpinner.stopAnimation(nil)
            resultStopButton.isHidden = true
            wordHeadlineLabel.isHidden = true
            phoneticLabel.isHidden = true
            dictPartsLabel.isHidden = true
            errorActionRow.isHidden = true
            resultActionRow.isHidden = true
            resultTextView.textColor = .tertiaryLabelColor
            resultTextView.string = L10n.tr("translation.result.idle")

        case .loading:
            resultSpinner.startAnimation(nil)
            resultStopButton.isHidden = false
            wordHeadlineLabel.isHidden = true
            phoneticLabel.isHidden = true
            dictPartsLabel.isHidden = true
            errorActionRow.isHidden = true
            resultActionRow.isHidden = true
            resultTextView.textColor = .secondaryLabelColor
            resultTextView.string = L10n.tr("translation.result.translating")

        case .streaming(_, let text):
            resultSpinner.startAnimation(nil)
            resultStopButton.isHidden = false
            wordHeadlineLabel.isHidden = true
            phoneticLabel.isHidden = true
            dictPartsLabel.isHidden = true
            errorActionRow.isHidden = true
            resultActionRow.isHidden = text.isEmpty
            resultSpeakButton.isEnabled = false
            resultCopyButton.isEnabled = !text.isEmpty
            resultTextView.textColor = .labelColor
            resultTextView.string = text

        case .completed(let result):
            resultSpinner.stopAnimation(nil)
            resultStopButton.isHidden = true
            errorActionRow.isHidden = true
            resultActionRow.isHidden = false
            resultSpeakButton.isEnabled = !result.translatedText.isEmpty
            resultCopyButton.isEnabled = !result.translatedText.isEmpty
            resultTextView.textColor = .labelColor
            resultTextView.string = result.translatedText

            let trimmedSource = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let showWordHeadline = NaturalLanguageDetector.isLikelyWordOrShortPhrase(trimmedSource)
                && !trimmedSource.isEmpty
                && result.engine == .googleWeb
            if showWordHeadline {
                wordHeadlineLabel.stringValue = trimmedSource
                wordHeadlineLabel.isHidden = false
            } else {
                wordHeadlineLabel.isHidden = true
            }

            if let phonetic = result.phonetic, !phonetic.isEmpty {
                phoneticLabel.stringValue = "/ \(phonetic) /"
                phoneticLabel.isHidden = false
            } else {
                phoneticLabel.isHidden = true
            }

            if !result.dictionaryParts.isEmpty {
                dictPartsLabel.attributedStringValue = Self.formatDictionaryParts(result.dictionaryParts)
                dictPartsLabel.isHidden = false
            } else {
                dictPartsLabel.isHidden = true
            }

        case .failed(let message, let missingAPIKey):
            resultSpinner.stopAnimation(nil)
            resultStopButton.isHidden = true
            wordHeadlineLabel.isHidden = true
            phoneticLabel.isHidden = true
            dictPartsLabel.isHidden = true
            resultActionRow.isHidden = true
            resultTextView.textColor = .systemRed
            resultTextView.string = message
            openInBrowserErrorButton.isHidden = (selectedEngine != .googleWeb)
            openAPIKeySettingsButton.isHidden = !missingAPIKey
            errorActionRow.isHidden = false
        }

        updateResultTextViewHeight()
    }

    private func renderDictionaryEntry() {
        if let entry = dictionaryEntry {
            dictionaryTitleLabel.stringValue = L10n.format("translation.section.system_dictionary_term", entry.term)
            dictionaryBodyLabel.stringValue = entry.definition
            dictionaryCard.isHidden = false
            dictionaryBodyWrapper.isHidden = isDictionaryCollapsed
            dictionaryCollapseButton.setSymbol(isDictionaryCollapsed ? "chevron.right" : "chevron.down")
        } else {
            dictionaryCard.isHidden = true
        }
    }

    private func updateResultTextViewHeight() {
        guard let layoutManager = resultTextView.layoutManager,
              let textContainer = resultTextView.textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        resultTextHeightConstraint.constant = max(24, ceil(used.height) + 4)
    }

    static func formatDictionaryParts(_ parts: [TranslationDictionaryPart]) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5

        for (index, part) in parts.enumerated() {
            if index > 0 {
                output.append(NSAttributedString(string: "\n"))
            }
            output.append(NSAttributedString(
                string: "\(part.abbreviatedPartOfSpeech)  ",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
                    .foregroundColor: TranslationPalette.partOfSpeechText,
                    .paragraphStyle: paragraph,
                ]
            ))
            output.append(NSAttributedString(
                string: part.meanings.prefix(8).joined(separator: "; "),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: paragraph,
                ]
            ))
        }
        return output
    }

    // MARK: - Actions

    private func submitTranslation() {
        let text = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            updateDictionaryEntry(nil)
            updateResultState(.idle)
            return
        }
        onTranslateRequested?(text, sourceLanguage, targetLanguage, selectedEngine)
    }

    @objc private func togglePinClicked() {
        setPinned(!isPinned)
    }

    @objc private func openBrowserClicked() {
        let text = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let effSource = sourceLanguage.isConcrete ? sourceLanguage : (detectedSourceLanguage ?? .auto)
        let effTarget = targetLanguage.isConcrete ? targetLanguage : resolvedTargetLanguage
        onOpenInBrowser?(text, effSource, effTarget)
    }

    @objc private func engineChanged() {
        let index = max(0, min(TranslationEngineKind.allCases.count - 1, enginePopup.indexOfSelectedItem))
        selectedEngine = TranslationEngineKind.allCases[index]
        updateServiceIcon()
        onEngineChanged?(selectedEngine)
        if !sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            submitTranslation()
        } else {
            renderResultState()
        }
    }

    @objc private func settingsClicked() {
        onOpenSettings?()
    }

    @objc private func clearSourceClicked() {
        sourceTextView.string = ""
        sourceTextView.needsDisplay = true
        detectedSourceLanguage = nil
        updateSourceFooterVisibility()
        onCancelTranslation?()
        updateDictionaryEntry(nil)
        updateResultState(.idle)
        rebuildLanguagePopups()
        view.window?.makeFirstResponder(sourceTextView)
    }

    @objc private func speakSourceClicked() {
        let lang = sourceLanguage.isConcrete ? sourceLanguage : (detectedSourceLanguage ?? secondaryLanguage)
        onSpeakRequested?(sourceTextView.string, lang, "source")
    }

    @objc private func copySourceClicked() {
        let text = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onCopyText?(text)
        sourceCopyButton.flashTemporarySymbol("checkmark")
    }

    @objc private func retryTranslationClicked() {
        submitTranslation()
    }

    @objc private func sourceLanguageChanged() {
        let index = max(0, min(TranslationLanguage.allCases.count - 1, sourceLanguagePopup.indexOfSelectedItem))
        sourceLanguage = TranslationLanguage.allCases[index]
        submitTranslation()
    }

    @objc private func targetLanguageChanged() {
        let index = max(0, min(TranslationLanguage.allCases.count - 1, targetLanguagePopup.indexOfSelectedItem))
        targetLanguage = TranslationLanguage.allCases[index]
        submitTranslation()
    }

    @objc private func swapLanguagesClicked() {
        let effectiveSource = sourceLanguage.isConcrete ? sourceLanguage : (detectedSourceLanguage ?? primaryLanguage)
        let effectiveTarget = targetLanguage.isConcrete ? targetLanguage : resolvedTargetLanguage
        guard effectiveSource != effectiveTarget else { return }
        sourceLanguage = effectiveTarget
        targetLanguage = effectiveSource
        detectedSourceLanguage = nil
        resolvedTargetLanguage = effectiveSource
        detectedPill.update(detectedLanguage: nil)
        rebuildLanguagePopups()
        if let translated = currentTranslatedText, !translated.isEmpty {
            setSourceText(translated, focusInput: false)
        }
        submitTranslation()
    }

    @objc private func stopTranslationClicked() {
        onCancelTranslation?()
    }

    @objc private func toggleResultCollapseClicked() {
        isResultCollapsed.toggle()
        renderResultState()
    }

    @objc private func toggleDictionaryCollapseClicked() {
        isDictionaryCollapsed.toggle()
        renderDictionaryEntry()
    }

    @objc private func speakTargetClicked() {
        guard let text = currentTranslatedText else { return }
        let lang = targetLanguage.isConcrete ? targetLanguage : resolvedTargetLanguage
        onSpeakRequested?(text, lang, "target")
    }

    @objc private func copyTargetClicked() {
        copyCurrentTranslation()
    }

    @objc private func openAccessibilityClicked() {
        onOpenAccessibilitySettings?()
    }
}
