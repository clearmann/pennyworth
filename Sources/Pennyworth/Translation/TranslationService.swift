import Foundation

protocol TranslationServicing: Sendable {
    func lookupSystemDictionary(for text: String, enabled: Bool) -> SystemDictionaryEntry?
    func resolveLanguages(
        text: String,
        sourcePreference: TranslationLanguage,
        targetPreference: TranslationLanguage,
        settings: TranslationSettings
    ) -> ResolvedLanguagePair
    func translate(
        text: String,
        sourcePreference: TranslationLanguage,
        targetPreference: TranslationLanguage,
        engineOverride: TranslationEngineKind?,
        settings: TranslationSettings,
        onDelta: (@Sendable (String) async -> Void)?
    ) async throws -> TranslationResult
    func testOpenAIConnection(config: OpenAITranslationConfig, apiKeyOverride: String?) async throws -> (output: String, latencyMs: Int)
}

/// Orchestrates language detection, optional macOS system dictionary lookup,
/// and translation execution across Google Web (keyless) and OpenAI-compatible LLMs.
final class TranslationService: TranslationServicing {
    private let googleProvider: GoogleWebTranslationProvider
    private let openAIProvider: OpenAITranslationProvider
    private let secretStore: TranslationSecretStoring
    private let dictionaryService: SystemDictionaryLookingUp
    private let languageDetector: LanguageDetecting

    init(
        googleProvider: GoogleWebTranslationProvider = GoogleWebTranslationProvider(),
        openAIProvider: OpenAITranslationProvider = OpenAITranslationProvider(),
        secretStore: TranslationSecretStoring = KeychainTranslationSecretStore(),
        dictionaryService: SystemDictionaryLookingUp = SystemDictionaryService(),
        languageDetector: LanguageDetecting = NaturalLanguageDetector()
    ) {
        self.googleProvider = googleProvider
        self.openAIProvider = openAIProvider
        self.secretStore = secretStore
        self.dictionaryService = dictionaryService
        self.languageDetector = languageDetector
    }

    func lookupSystemDictionary(for text: String, enabled: Bool) -> SystemDictionaryEntry? {
        guard enabled else { return nil }
        return dictionaryService.lookup(text)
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
            secondary: settings.secondaryLanguage,
            detector: languageDetector
        )
    }

    func translate(
        text: String,
        sourcePreference: TranslationLanguage,
        targetPreference: TranslationLanguage,
        engineOverride: TranslationEngineKind? = nil,
        settings: TranslationSettings,
        onDelta: (@Sendable (String) async -> Void)? = nil
    ) async throws -> TranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TranslationError.emptyText
        }
        guard trimmed.count <= TranslationRequest.maxCharacterCount else {
            throw TranslationError.textTooLong(TranslationRequest.maxCharacterCount)
        }

        let resolved = resolveLanguages(
            text: trimmed,
            sourcePreference: sourcePreference,
            targetPreference: targetPreference,
            settings: settings
        )
        let isWord = NaturalLanguageDetector.isLikelyWordOrShortPhrase(trimmed)
        let request = TranslationRequest(
            text: trimmed,
            sourceLanguage: sourcePreference.isConcrete ? sourcePreference : (resolved.detectedSource ?? .auto),
            targetLanguage: resolved.effectiveTarget,
            isWordLookup: isWord
        )

        let engine = engineOverride ?? settings.engine
        switch engine {
        case .googleWeb:
            let result = try await googleProvider.translate(request)
            if result.detectedSourceLanguage == nil, let detected = resolved.detectedSource {
                return TranslationResult(
                    translatedText: result.translatedText,
                    detectedSourceLanguage: detected,
                    targetLanguage: result.targetLanguage,
                    engine: result.engine,
                    engineLabel: result.engineLabel,
                    phonetic: result.phonetic,
                    dictionaryParts: result.dictionaryParts
                )
            }
            return result

        case .openAICompatible:
            let apiKey = try secretStore.apiKey()
            return try await openAIProvider.translate(
                request,
                config: settings.openAI,
                apiKey: apiKey,
                onDelta: onDelta
            )
        }
    }

    func testOpenAIConnection(
        config: OpenAITranslationConfig,
        apiKeyOverride: String? = nil
    ) async throws -> (output: String, latencyMs: Int) {
        let apiKey: String?
        if let override = apiKeyOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            apiKey = override
        } else {
            apiKey = try secretStore.apiKey()
        }

        let probeConfig = OpenAITranslationConfig(
            baseURL: config.baseURL,
            model: config.model,
            systemPrompt: "",
            temperature: config.temperature,
            streaming: false
        )
        let probeRequest = TranslationRequest(
            text: "Hello",
            sourceLanguage: .en,
            targetLanguage: .zhHans,
            isWordLookup: false
        )
        let startedAt = Date()
        let result = try await openAIProvider.translate(
            probeRequest,
            config: probeConfig,
            apiKey: apiKey,
            onDelta: nil
        )
        let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
        return (result.translatedText, elapsedMs)
    }
}
