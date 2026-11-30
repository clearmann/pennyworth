@testable import Pennyworth
import Carbon
import XCTest

final class TranslationModelsAndLanguageTests: XCTestCase {
    // MARK: - OpenAI Endpoint Normalization

    func testOpenAIEndpointURLNormalizationAndLocalhostDetection() {
        let openAI = OpenAITranslationConfig(baseURL: "https://api.openai.com/v1")
        XCTAssertEqual(openAI.resolvedChatCompletionsURL()?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertFalse(openAI.isLocalEndpoint)

        let deepSeekRoot = OpenAITranslationConfig(baseURL: "https://api.deepseek.com")
        XCTAssertEqual(deepSeekRoot.resolvedChatCompletionsURL()?.absoluteString, "https://api.deepseek.com/v1/chat/completions")

        let deepSeekSlash = OpenAITranslationConfig(baseURL: "https://api.deepseek.com/")
        XCTAssertEqual(deepSeekSlash.resolvedChatCompletionsURL()?.absoluteString, "https://api.deepseek.com/v1/chat/completions")

        let explicitFull = OpenAITranslationConfig(baseURL: "https://proxy.example.com/custom/v1/chat/completions")
        XCTAssertEqual(explicitFull.resolvedChatCompletionsURL()?.absoluteString, "https://proxy.example.com/custom/v1/chat/completions")

        let ollama = OpenAITranslationConfig(baseURL: "http://localhost:11434/v1")
        XCTAssertEqual(ollama.resolvedChatCompletionsURL()?.absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertTrue(ollama.isLocalEndpoint)

        let loopbackIP = OpenAITranslationConfig(baseURL: "http://127.0.0.1:8080/v1")
        XCTAssertTrue(loopbackIP.isLocalEndpoint)

        XCTAssertNil(OpenAITranslationConfig(baseURL: "ftp://example.com/v1").resolvedChatCompletionsURL())
        XCTAssertNil(OpenAITranslationConfig(baseURL: "not-a-url").resolvedChatCompletionsURL())
        XCTAssertNil(OpenAITranslationConfig(baseURL: "   ").resolvedChatCompletionsURL())
    }

    // MARK: - Settings Persistence, Validation & Legacy Migration

    func testTranslationSettingsPersistExplicitNilHotKeyAndRoundTrip() throws {
        let suite = "TranslationSettings.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.settings.translation.hotKey, TranslationSettings.defaultHotKey)
        XCTAssertEqual(store.settings.translation.engine, .googleWeb)

        let custom = TranslationSettings(
            hotKey: nil,
            engine: .openAICompatible,
            primaryLanguage: .zhHans,
            secondaryLanguage: .ja,
            enableSystemDictionary: false,
            rememberWindowPosition: true,
            openAI: OpenAITranslationConfig(
                baseURL: "https://api.deepseek.com/v1",
                model: "deepseek-chat",
                systemPrompt: "Translate into {target_lang}",
                temperature: 0.4,
                streaming: false
            )
        )
        let updated = LauncherSettings(
            hotKey: .optionSpace,
            searchDirectories: [],
            searchEngine: .google,
            rememberUsage: true,
            translation: custom
        )
        try store.save(updated)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertNil(reloaded.warning)
        XCTAssertEqual(reloaded.settings.translation, custom)
        XCTAssertNil(reloaded.settings.translation.hotKey, "Explicit null hotkey must stay disabled after reload")
    }

    func testLegacySettingsWithoutTranslationOfferDefaultOrMigrateToDisabledOnCollision() throws {
        // Case 1: No collision -> receives default ⌥D hotkey cleanly.
        let suite1 = "LegacyTranslationOK.\(UUID())"
        let defaults1 = try XCTUnwrap(UserDefaults(suiteName: suite1))
        defer { defaults1.removePersistentDomain(forName: suite1) }
        defaults1.set(
            Data("{\"hotKey\":\"optionSpace\",\"searchDirectories\":[],\"searchEngine\":\"google\",\"rememberUsage\":true}".utf8),
            forKey: "launcher.settings.v1"
        )
        let store1 = SettingsStore(defaults: defaults1)
        XCTAssertEqual(store1.settings.translation.hotKey, TranslationSettings.defaultHotKey)
        XCTAssertNil(store1.warning)

        // Case 2: Existing hotKey already uses ⌥S -> migrates translation hotKey to nil with warning instead of corrupting settings.
        let suite2 = "LegacyTranslationCollision.\(UUID())"
        let defaults2 = try XCTUnwrap(UserDefaults(suiteName: suite2))
        defer { defaults2.removePersistentDomain(forName: suite2) }
        let collidingJSON = """
        {
            "hotKey": {"keyCode": \(kVK_ANSI_S), "modifiers": \(optionKey)},
            "searchDirectories": ["/tmp"],
            "searchEngine": "bing",
            "rememberUsage": false,
            "screenshotHotKey": "controlOptionP"
        }
        """
        defaults2.set(Data(collidingJSON.utf8), forKey: "launcher.settings.v1")
        let store2 = SettingsStore(defaults: defaults2)
        XCTAssertEqual(store2.settings.searchEngine, .bing, "User settings must be preserved during migration")
        XCTAssertNil(store2.settings.translation.hotKey)
        XCTAssertNotNil(store2.warning)
    }

    func testTranslationSettingsValidationAndHotKeyConflicts() throws {
        let suite = "TranslationValidation.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)

        // Same primary and secondary language rejected.
        XCTAssertThrowsError(try TranslationSettings.validate(
            TranslationSettings(primaryLanguage: .en, secondaryLanguage: .en)
        ))
        // Auto as primary or secondary rejected.
        XCTAssertThrowsError(try TranslationSettings.validate(
            TranslationSettings(primaryLanguage: .auto, secondaryLanguage: .en)
        ))
        // Invalid endpoint, empty model, out-of-range temperature, overly long prompt rejected.
        XCTAssertThrowsError(try TranslationSettings.validate(
            TranslationSettings(openAI: OpenAITranslationConfig(baseURL: "not-a-url"))
        ))
        XCTAssertThrowsError(try TranslationSettings.validate(
            TranslationSettings(openAI: OpenAITranslationConfig(model: "   "))
        ))
        XCTAssertThrowsError(try TranslationSettings.validate(
            TranslationSettings(openAI: OpenAITranslationConfig(temperature: 2.5))
        ))
        XCTAssertThrowsError(try TranslationSettings.validate(
            TranslationSettings(openAI: OpenAITranslationConfig(systemPrompt: String(repeating: "a", count: 4_001)))
        ))

        // Hotkey collision with launcher or ⌘, rejected.
        XCTAssertThrowsError(try store.save(LauncherSettings(
            hotKey: .optionSpace,
            searchDirectories: [],
            searchEngine: .google,
            rememberUsage: true,
            translation: TranslationSettings(hotKey: .optionSpace)
        )))
        XCTAssertThrowsError(try store.save(LauncherSettings(
            hotKey: .optionSpace,
            searchDirectories: [],
            searchEngine: .google,
            rememberUsage: true,
            translation: TranslationSettings(hotKey: .commandComma)
        )))

        // Modifier-tap and extended function keys (F18) are allowed for translation hotkey.
        let doubleTap = LauncherSettings(
            hotKey: .optionSpace,
            searchDirectories: [],
            searchEngine: .google,
            rememberUsage: true,
            translation: TranslationSettings(hotKey: .doubleTap(.shift))
        )
        try store.save(doubleTap)
        XCTAssertEqual(SettingsStore(defaults: defaults).settings.translation.hotKey, .doubleTap(.shift))

        let f18 = LauncherSettings(
            hotKey: .optionSpace,
            searchDirectories: [],
            searchEngine: .google,
            rememberUsage: true,
            translation: TranslationSettings(hotKey: .custom(keyCode: UInt32(kVK_F18), modifiers: 0))
        )
        try store.save(f18)
        XCTAssertEqual(SettingsStore(defaults: defaults).settings.translation.hotKey, .custom(keyCode: UInt32(kVK_F18), modifiers: 0))
    }

    // MARK: - Language Detection & Routing

    func testLanguageDetectionAndBobStyleAutoTargetRouting() {
        let detector = NaturalLanguageDetector()
        XCTAssertEqual(detector.detectLanguage(for: "Eventual consistency guarantees convergence."), .en)
        XCTAssertEqual(detector.detectLanguage(for: "最终一致性保证在没有新更新的情况下最终收敛。"), .zhHans)
        XCTAssertEqual(detector.detectLanguage(for: "これはテストの文章です"), .ja)
        XCTAssertEqual(detector.detectLanguage(for: "안녕하세요 반갑습니다"), .ko)
        XCTAssertEqual(detector.detectLanguage(for: "Привет мир"), .ru)
        XCTAssertEqual(detector.detectLanguage(for: "你好"), .zhHans)
        XCTAssertEqual(detector.detectLanguage(for: "歡迎使用翻譯功能"), .zhHant)
        XCTAssertEqual(detector.detectLanguage(for: "OK"), .en)

        // English -> Primary (zh-Hans)
        let enToZh = NaturalLanguageDetector.resolveLanguages(
            text: "Hello world",
            sourcePreference: .auto,
            targetPreference: .auto,
            primary: .zhHans,
            secondary: .en
        )
        XCTAssertEqual(enToZh.detectedSource, .en)
        XCTAssertEqual(enToZh.effectiveTarget, .zhHans)

        // Chinese -> Secondary (en)
        let zhToEn = NaturalLanguageDetector.resolveLanguages(
            text: "划词快捷键翻译非常方便",
            sourcePreference: .auto,
            targetPreference: .auto,
            primary: .zhHans,
            secondary: .en
        )
        XCTAssertEqual(zhToEn.detectedSource, .zhHans)
        XCTAssertEqual(zhToEn.effectiveTarget, .en)

        // Japanese -> Primary (zh-Hans)
        let jaToZh = NaturalLanguageDetector.resolveLanguages(
            text: "ありがとうございます",
            sourcePreference: .auto,
            targetPreference: .auto,
            primary: .zhHans,
            secondary: .en
        )
        XCTAssertEqual(jaToZh.detectedSource, .ja)
        XCTAssertEqual(jaToZh.effectiveTarget, .zhHans)

        // Explicit target overrides auto routing
        let explicitTarget = NaturalLanguageDetector.resolveLanguages(
            text: "Hello world",
            sourcePreference: .auto,
            targetPreference: .ja,
            primary: .zhHans,
            secondary: .en
        )
        XCTAssertEqual(explicitTarget.effectiveTarget, .ja)
    }

    func testWordVsSentenceClassificationAndGoogleCodeMapping() {
        XCTAssertTrue(NaturalLanguageDetector.isLikelyWordOrShortPhrase("consistency"))
        XCTAssertTrue(NaturalLanguageDetector.isLikelyWordOrShortPhrase("eventual consistency"))
        XCTAssertTrue(NaturalLanguageDetector.isLikelyWordOrShortPhrase("最终一致性"))
        XCTAssertFalse(NaturalLanguageDetector.isLikelyWordOrShortPhrase("Eventual consistency guarantees convergence."))
        XCTAssertFalse(NaturalLanguageDetector.isLikelyWordOrShortPhrase("line one\nline two"))
        XCTAssertFalse(NaturalLanguageDetector.isLikelyWordOrShortPhrase("one two three four"))
        XCTAssertFalse(NaturalLanguageDetector.isLikelyWordOrShortPhrase("这是一段超过六个字的中文句子"))

        XCTAssertEqual(TranslationLanguage.fromGoogleCode("zh-CN"), .zhHans)
        XCTAssertEqual(TranslationLanguage.fromGoogleCode("zh-TW"), .zhHant)
        XCTAssertEqual(TranslationLanguage.fromGoogleCode("en-US"), .en)
        XCTAssertEqual(TranslationLanguage.fromGoogleCode("ja"), .ja)
        XCTAssertNil(TranslationLanguage.fromGoogleCode("unknown"))
    }

    func testInMemorySecretStoreCRUD() throws {
        let store = InMemoryTranslationSecretStore()
        XCTAssertNil(try store.apiKey())

        try store.setAPIKey("  sk-test-123  ")
        XCTAssertEqual(try store.apiKey(), "sk-test-123")

        try store.setAPIKey("   ")
        XCTAssertNil(try store.apiKey())

        try store.setAPIKey("sk-another")
        try store.deleteAPIKey()
        XCTAssertNil(try store.apiKey())
    }
}
