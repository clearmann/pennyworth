import Carbon
import Foundation

/// Supported translation languages. `.auto` means automatic detection (for source)
/// or automatic primary/secondary routing (for target).
enum TranslationLanguage: String, Codable, CaseIterable, Sendable {
    case auto
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en
    case ja
    case ko
    case fr
    case de
    case es
    case ru

    static var concreteCases: [TranslationLanguage] {
        allCases.filter { $0 != .auto }
    }

    var isConcrete: Bool { self != .auto }

    var title: String {
        L10n.tr("translation.lang.\(rawValue)")
    }

    var flagEmoji: String {
        switch self {
        case .auto: return "🌐"
        case .zhHans: return "🇨🇳"
        case .zhHant: return "🇹🇼"
        case .en: return "🇺🇸"
        case .ja: return "🇯🇵"
        case .ko: return "🇰🇷"
        case .fr: return "🇫🇷"
        case .de: return "🇩🇪"
        case .es: return "🇪🇸"
        case .ru: return "🇷🇺"
        }
    }

    /// Language code accepted by Google Translate web endpoint.
    var googleCode: String {
        switch self {
        case .auto: return "auto"
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        case .en: return "en"
        case .ja: return "ja"
        case .ko: return "ko"
        case .fr: return "fr"
        case .de: return "de"
        case .es: return "es"
        case .ru: return "ru"
        }
    }

    /// BCP-47 voice identifier for AVSpeechSynthesizer.
    var speechVoiceCode: String {
        switch self {
        case .auto, .en: return "en-US"
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        case .ja: return "ja-JP"
        case .ko: return "ko-KR"
        case .fr: return "fr-FR"
        case .de: return "de-DE"
        case .es: return "es-ES"
        case .ru: return "ru-RU"
        }
    }

    /// Human-readable English name used inside LLM system prompts.
    var promptName: String {
        switch self {
        case .auto: return "the source language"
        case .zhHans: return "Simplified Chinese"
        case .zhHant: return "Traditional Chinese"
        case .en: return "English"
        case .ja: return "Japanese"
        case .ko: return "Korean"
        case .fr: return "French"
        case .de: return "German"
        case .es: return "Spanish"
        case .ru: return "Russian"
        }
    }

    /// Maps Google Translate's returned language tag back to our enum.
    static func fromGoogleCode(_ raw: String) -> TranslationLanguage? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "zh-cn", "zh-hans", "zh": return .zhHans
        case "zh-tw", "zh-hk", "zh-hant": return .zhHant
        case "en": return .en
        case "ja": return .ja
        case "ko": return .ko
        case "fr": return .fr
        case "de": return .de
        case "es": return .es
        case "ru": return .ru
        default:
            if normalized.hasPrefix("en-") { return .en }
            if normalized.hasPrefix("zh-hans") { return .zhHans }
            if normalized.hasPrefix("zh-hant") { return .zhHant }
            if normalized.hasPrefix("fr-") { return .fr }
            if normalized.hasPrefix("de-") { return .de }
            if normalized.hasPrefix("es-") { return .es }
            return nil
        }
    }
}

enum TranslationEngineKind: String, Codable, CaseIterable, Sendable {
    case googleWeb
    case openAICompatible

    var title: String {
        L10n.tr("translation.engine.\(rawValue)")
    }

    var shortBadgeTitle: String {
        L10n.tr("translation.engine.short.\(rawValue)")
    }
}

/// Configuration for any OpenAI-compatible chat completions endpoint
/// (OpenAI, DeepSeek, Ollama, SiliconFlow, custom proxies, etc.).
/// The API key is stored separately in macOS Keychain.
struct OpenAITranslationConfig: Codable, Equatable, Sendable {
    static let defaultBaseURL = "https://api.openai.com/v1"
    static let defaultModel = "gpt-4o-mini"
    static let defaultTemperature: Double = 0.2
    static let temperatureRange: ClosedRange<Double> = 0.0...2.0
    static let maxSystemPromptLength = 4_000

    let baseURL: String
    let model: String
    let systemPrompt: String
    let temperature: Double
    let streaming: Bool

    static let defaults = OpenAITranslationConfig()

    init(
        baseURL: String = OpenAITranslationConfig.defaultBaseURL,
        model: String = OpenAITranslationConfig.defaultModel,
        systemPrompt: String = "",
        temperature: Double = OpenAITranslationConfig.defaultTemperature,
        streaming: Bool = true
    ) {
        self.baseURL = baseURL
        self.model = model
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.streaming = streaming
    }

    var trimmed: OpenAITranslationConfig {
        OpenAITranslationConfig(
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            temperature: temperature,
            streaming: streaming
        )
    }

    /// Normalizes common user inputs into a full `/chat/completions` URL:
    /// - `https://api.openai.com/v1` -> `https://api.openai.com/v1/chat/completions`
    /// - `https://api.deepseek.com` -> `https://api.deepseek.com/v1/chat/completions`
    /// - `https://proxy.example.com/v1/chat/completions` -> unchanged
    /// - `http://localhost:11434/v1` -> `http://localhost:11434/v1/chat/completions`
    func resolvedChatCompletionsURL() -> URL? {
        let raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty,
              let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }

        let trimmedRaw = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        let lowerPath = components.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if lowerPath.hasSuffix("chat/completions") {
            return URL(string: trimmedRaw)
        }
        if lowerPath.isEmpty {
            return URL(string: "\(trimmedRaw)/v1/chat/completions")
        }
        return URL(string: "\(trimmedRaw)/chat/completions")
    }

    /// Local model servers (e.g. Ollama / LM Studio) commonly accept requests without an API key.
    var isLocalEndpoint: Bool {
        guard let host = resolvedChatCompletionsURL()?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    private enum CodingKeys: String, CodingKey {
        case baseURL, model, systemPrompt, temperature, streaming
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = try values.decodeIfPresent(String.self, forKey: .baseURL) ?? Self.defaultBaseURL
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? Self.defaultModel
        systemPrompt = try values.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        temperature = try values.decodeIfPresent(Double.self, forKey: .temperature) ?? Self.defaultTemperature
        streaming = try values.decodeIfPresent(Bool.self, forKey: .streaming) ?? true
    }
}

struct TranslationSettings: Codable, Equatable, Sendable {
    /// Default hotkey: ⌥S for selection translation.
    static let defaultHotKey = HotKeyPreset.custom(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey))

    let hotKey: HotKeyPreset?
    let engine: TranslationEngineKind
    let primaryLanguage: TranslationLanguage
    let secondaryLanguage: TranslationLanguage
    let enableSystemDictionary: Bool
    let rememberWindowPosition: Bool
    let openAI: OpenAITranslationConfig

    static let defaults = TranslationSettings()

    init(
        hotKey: HotKeyPreset? = TranslationSettings.defaultHotKey,
        engine: TranslationEngineKind = .googleWeb,
        primaryLanguage: TranslationLanguage = .zhHans,
        secondaryLanguage: TranslationLanguage = .en,
        enableSystemDictionary: Bool = true,
        rememberWindowPosition: Bool = false,
        openAI: OpenAITranslationConfig = .defaults
    ) {
        self.hotKey = hotKey
        self.engine = engine
        self.primaryLanguage = primaryLanguage
        self.secondaryLanguage = secondaryLanguage
        self.enableSystemDictionary = enableSystemDictionary
        self.rememberWindowPosition = rememberWindowPosition
        self.openAI = openAI
    }

    func updating(
        hotKey: HotKeyPreset?? = nil,
        engine: TranslationEngineKind? = nil,
        primaryLanguage: TranslationLanguage? = nil,
        secondaryLanguage: TranslationLanguage? = nil,
        enableSystemDictionary: Bool? = nil,
        rememberWindowPosition: Bool? = nil,
        openAI: OpenAITranslationConfig? = nil
    ) -> TranslationSettings {
        TranslationSettings(
            hotKey: hotKey ?? self.hotKey,
            engine: engine ?? self.engine,
            primaryLanguage: primaryLanguage ?? self.primaryLanguage,
            secondaryLanguage: secondaryLanguage ?? self.secondaryLanguage,
            enableSystemDictionary: enableSystemDictionary ?? self.enableSystemDictionary,
            rememberWindowPosition: rememberWindowPosition ?? self.rememberWindowPosition,
            openAI: openAI ?? self.openAI
        )
    }

    private enum CodingKeys: String, CodingKey {
        case hotKey, engine, primaryLanguage, secondaryLanguage
        case enableSystemDictionary, rememberWindowPosition, openAI
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if values.contains(.hotKey) {
            hotKey = try values.decodeIfPresent(HotKeyPreset.self, forKey: .hotKey)
        } else {
            hotKey = Self.defaultHotKey
        }
        engine = try values.decodeIfPresent(TranslationEngineKind.self, forKey: .engine) ?? .googleWeb
        primaryLanguage = try values.decodeIfPresent(TranslationLanguage.self, forKey: .primaryLanguage) ?? .zhHans
        secondaryLanguage = try values.decodeIfPresent(TranslationLanguage.self, forKey: .secondaryLanguage) ?? .en
        enableSystemDictionary = try values.decodeIfPresent(Bool.self, forKey: .enableSystemDictionary) ?? true
        rememberWindowPosition = try values.decodeIfPresent(Bool.self, forKey: .rememberWindowPosition) ?? false
        openAI = try values.decodeIfPresent(OpenAITranslationConfig.self, forKey: .openAI) ?? .defaults
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        if let hotKey {
            try values.encode(hotKey, forKey: .hotKey)
        } else {
            try values.encodeNil(forKey: .hotKey)
        }
        try values.encode(engine, forKey: .engine)
        try values.encode(primaryLanguage, forKey: .primaryLanguage)
        try values.encode(secondaryLanguage, forKey: .secondaryLanguage)
        try values.encode(enableSystemDictionary, forKey: .enableSystemDictionary)
        try values.encode(rememberWindowPosition, forKey: .rememberWindowPosition)
        try values.encode(openAI, forKey: .openAI)
    }

    static func validate(_ value: TranslationSettings) throws {
        guard value.primaryLanguage.isConcrete, value.secondaryLanguage.isConcrete else {
            throw TranslationError.invalidLanguagePair
        }
        guard value.primaryLanguage != value.secondaryLanguage else {
            throw TranslationError.invalidLanguagePair
        }
        let openAI = value.openAI.trimmed
        guard openAI.resolvedChatCompletionsURL() != nil else {
            throw TranslationError.invalidEndpoint(openAI.baseURL)
        }
        guard !openAI.model.isEmpty else {
            throw TranslationError.missingModel
        }
        guard OpenAITranslationConfig.temperatureRange.contains(openAI.temperature) else {
            throw TranslationError.invalidTemperature
        }
        guard openAI.systemPrompt.count <= OpenAITranslationConfig.maxSystemPromptLength else {
            throw TranslationError.systemPromptTooLong
        }
    }
}

// MARK: - Request / Result / Error Models

struct TranslationRequest: Equatable, Sendable {
    static let maxCharacterCount = 8_000

    let text: String
    let sourceLanguage: TranslationLanguage
    let targetLanguage: TranslationLanguage
    let isWordLookup: Bool

    init(
        text: String,
        sourceLanguage: TranslationLanguage,
        targetLanguage: TranslationLanguage,
        isWordLookup: Bool = false
    ) {
        self.text = text
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.isWordLookup = isWordLookup
    }
}

struct TranslationDictionaryPart: Equatable, Sendable {
    let partOfSpeech: String
    let meanings: [String]

    /// Compact Bob/Easydict-style abbreviation (e.g. "adjective" -> "adj.", "noun" -> "n.").
    var abbreviatedPartOfSpeech: String {
        let key = partOfSpeech.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "noun", "名词": return "n."
        case "verb", "动词": return "v."
        case "adjective", "形容词": return "adj."
        case "adverb", "副词": return "adv."
        case "pronoun", "代词": return "pron."
        case "preposition", "介词": return "prep."
        case "conjunction", "连词": return "conj."
        case "interjection", "感叹词": return "int."
        case "article", "冠词": return "art."
        case "auxiliary verb": return "aux."
        case "abbreviation", "缩写": return "abbr."
        default: return partOfSpeech
        }
    }
}

struct TranslationResult: Equatable, Sendable {
    let translatedText: String
    let detectedSourceLanguage: TranslationLanguage?
    let targetLanguage: TranslationLanguage
    let engine: TranslationEngineKind
    let engineLabel: String
    let phonetic: String?
    let dictionaryParts: [TranslationDictionaryPart]

    init(
        translatedText: String,
        detectedSourceLanguage: TranslationLanguage?,
        targetLanguage: TranslationLanguage,
        engine: TranslationEngineKind,
        engineLabel: String? = nil,
        phonetic: String? = nil,
        dictionaryParts: [TranslationDictionaryPart] = []
    ) {
        self.translatedText = translatedText
        self.detectedSourceLanguage = detectedSourceLanguage
        self.targetLanguage = targetLanguage
        self.engine = engine
        self.engineLabel = engineLabel ?? engine.shortBadgeTitle
        self.phonetic = phonetic
        self.dictionaryParts = dictionaryParts
    }
}

enum TranslationStreamEvent: Equatable, Sendable {
    case delta(String)
    case completed(TranslationResult)
}

struct SystemDictionaryEntry: Equatable, Sendable {
    let term: String
    let definition: String
}

enum TranslationError: LocalizedError, Equatable, Sendable {
    case emptyText
    case textTooLong(Int)
    case invalidLanguagePair
    case invalidEndpoint(String)
    case missingModel
    case missingAPIKey
    case invalidTemperature
    case systemPromptTooLong
    case rateLimited(engine: TranslationEngineKind)
    case serverError(statusCode: Int, message: String)
    case invalidResponse(String)
    case networkFailure(String)
    case keychainFailure(OSStatus)

    var errorDescription: String? {
        switch self {
        case .emptyText:
            return L10n.tr("translation.error.empty_text")
        case .textTooLong(let maxCount):
            return L10n.format("translation.error.text_too_long", maxCount)
        case .invalidLanguagePair:
            return L10n.tr("translation.error.invalid_language_pair")
        case .invalidEndpoint(let raw):
            return L10n.format("translation.error.invalid_endpoint", raw)
        case .missingModel:
            return L10n.tr("translation.error.missing_model")
        case .missingAPIKey:
            return L10n.tr("translation.error.missing_api_key")
        case .invalidTemperature:
            return L10n.tr("translation.error.invalid_temperature")
        case .systemPromptTooLong:
            return L10n.tr("translation.error.system_prompt_too_long")
        case .rateLimited(let engine):
            switch engine {
            case .googleWeb:
                return L10n.tr("translation.error.google_rate_limited")
            case .openAICompatible:
                return L10n.tr("translation.error.rate_limited")
            }
        case .serverError(let code, let message):
            return L10n.format("translation.error.server_error", code, message)
        case .invalidResponse(let detail):
            return L10n.format("translation.error.invalid_response", detail)
        case .networkFailure(let detail):
            return L10n.format("translation.error.network_failure", detail)
        case .keychainFailure(let status):
            return L10n.format("translation.error.keychain_failure", Int(status))
        }
    }
}
