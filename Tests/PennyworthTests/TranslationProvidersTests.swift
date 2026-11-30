@testable import Pennyworth
import Foundation
import XCTest

private final class MockHTTPTransport: HTTPTransporting, @unchecked Sendable {
    var handler: ((URLRequest) async throws -> (Data, HTTPURLResponse))?
    private(set) var capturedRequests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        capturedRequests.append(request)
        guard let handler else {
            throw TranslationError.networkFailure("No handler configured")
        }
        return try await handler(request)
    }
}

private final class MockStreamingTransport: HTTPStreamingTransporting, @unchecked Sendable {
    var handler: ((URLRequest) async throws -> (HTTPURLResponse, [String]))?
    private(set) var capturedRequests: [URLRequest] = []

    func streamLines(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        capturedRequests.append(request)
        guard let handler else {
            throw TranslationError.networkFailure("No streaming handler configured")
        }
        let (response, lines) = try await handler(request)
        let stream = AsyncThrowingStream<String, Error> { continuation in
            for line in lines {
                continuation.yield(line)
            }
            continuation.finish()
        }
        return (response, stream)
    }
}

private struct MockSystemDictionary: SystemDictionaryLookingUp {
    let entries: [String: String]
    func lookup(_ text: String) -> SystemDictionaryEntry? {
        guard let definition = entries[text] else { return nil }
        return SystemDictionaryEntry(term: text, definition: definition)
    }
}

final class TranslationProvidersTests: XCTestCase {
    // MARK: - Google Web Provider

    func testGoogleWebBuildsRequestAndParsesMultiSegmentPhoneticAndDictionary() async throws {
        let transport = MockHTTPTransport()
        let payload = """
        [
          [
            ["一致性", "consistency", null, null, 1],
            [null, null, "Yīzhì xìng", "kənˈsistənsē"]
          ],
          [
            ["noun", ["一致性", "连贯性", "稠度"], null, null]
          ],
          "en"
        ]
        """
        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(payload.utf8), response)
        }

        let provider = GoogleWebTranslationProvider(transport: transport)
        let result = try await provider.translate(TranslationRequest(
            text: "consistency",
            sourceLanguage: .auto,
            targetLanguage: .zhHans,
            isWordLookup: true
        ))

        let sentURL = try XCTUnwrap(transport.capturedRequests.first?.url)
        XCTAssertEqual(sentURL.host, "translate.google.com")
        let items = URLComponents(url: sentURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "sl" })?.value, "auto")
        XCTAssertEqual(items.first(where: { $0.name == "tl" })?.value, "zh-CN")
        XCTAssertEqual(items.first(where: { $0.name == "q" })?.value, "consistency")
        XCTAssertEqual(items.first(where: { $0.name == "dj" })?.value, "1")
        XCTAssertEqual(items.first(where: { $0.name == "ie" })?.value, "UTF-8")

        XCTAssertEqual(result.translatedText, "一致性")
        XCTAssertEqual(result.phonetic, "kənˈsistənsē")
        XCTAssertEqual(result.detectedSourceLanguage, .en)
        XCTAssertEqual(result.dictionaryParts.count, 1)
        XCTAssertEqual(result.dictionaryParts[0].partOfSpeech, "noun")
        XCTAssertEqual(result.dictionaryParts[0].meanings, ["一致性", "连贯性", "稠度"])
    }

    func testGoogleWebUsesTranslateGoogleComWithDj1WordVsSentenceSplittingAndPlusEncoding() async throws {
        let transport = MockHTTPTransport()
        let sentenceJSON = """
        {
          "sentences": [
            {"trans": "第一句。", "orig": "C++ and vite+aurmise.", "backend": 1},
            {"trans": "第二句。", "orig": "Second sentence.", "backend": 1}
          ],
          "src": "en",
          "ld_result": {
            "extended_srclangs": ["en"]
          }
        }
        """
        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(sentenceJSON.utf8), response)
        }

        let provider = GoogleWebTranslationProvider(transport: transport)
        let sentenceResult = try await provider.translate(TranslationRequest(
            text: "C++ and vite+aurmise",
            sourceLanguage: .auto,
            targetLanguage: .zhHans,
            isWordLookup: false
        ))

        let sentenceRequest = try XCTUnwrap(transport.capturedRequests.last)
        let sentenceURL = try XCTUnwrap(sentenceRequest.url)
        XCTAssertEqual(sentenceURL.host, "translate.google.com")
        XCTAssertEqual(sentenceURL.path, "/translate_a/single")
        XCTAssertTrue(sentenceURL.absoluteString.contains("C%2B%2B"))
        XCTAssertTrue(sentenceURL.absoluteString.contains("vite%2Baurmise"))

        let sentenceItems = URLComponents(url: sentenceURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let sentenceDTValues = sentenceItems.filter { $0.name == "dt" }.compactMap(\.value)
        XCTAssertEqual(sentenceDTValues, ["t"])
        XCTAssertEqual(sentenceItems.first(where: { $0.name == "client" })?.value, "gtx")
        XCTAssertEqual(sentenceItems.first(where: { $0.name == "dj" })?.value, "1")
        XCTAssertEqual(sentenceItems.first(where: { $0.name == "ie" })?.value, "UTF-8")
        XCTAssertEqual(sentenceResult.translatedText, "第一句。第二句。")
        XCTAssertEqual(sentenceResult.detectedSourceLanguage, .en)

        let wordJSON = """
        {
          "sentences": [
            {"trans": "一致", "orig": "一致性", "backend": 1},
            {"translit": "Yīzhì", "src_translit": "kənˈsistənsē"}
          ],
          "dict": [
            {"pos": "noun", "terms": ["一致性", "連貫性"]}
          ],
          "src": "zh-CN",
          "ld_result": {
            "extended_srclangs": ["zh-TW"]
          }
        }
        """
        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(wordJSON.utf8), response)
        }

        let wordResult = try await provider.translate(TranslationRequest(
            text: "consistency",
            sourceLanguage: .auto,
            targetLanguage: .en,
            isWordLookup: true
        ))

        let wordURL = try XCTUnwrap(transport.capturedRequests.last?.url)
        let wordItems = URLComponents(url: wordURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let wordDTValues = wordItems.filter { $0.name == "dt" }.compactMap(\.value)
        XCTAssertEqual(wordDTValues, ["t", "bd", "rm"])
        XCTAssertEqual(wordResult.translatedText, "一致")
        XCTAssertEqual(wordResult.phonetic, "kənˈsistənsē")
        XCTAssertEqual(wordResult.detectedSourceLanguage, .zhHant)
        XCTAssertEqual(wordResult.dictionaryParts.count, 1)
        XCTAssertEqual(wordResult.dictionaryParts[0].partOfSpeech, "noun")
        XCTAssertEqual(wordResult.dictionaryParts[0].meanings, ["一致性", "連貫性"])
    }

    func testGoogleWebHandles429RateLimitAndSanitizesHTMLErrors() async throws {
        let transport = MockHTTPTransport()
        let googleSorryHTML = """
        <html><head><meta http-equiv="content-type" content="text/html; charset=utf-8"/><title>Sorry...</title><style> body { font-family: verdana, arial, sans-serif; background-color: #fff; color: #000; }</style></head><body>Our systems have detected unusual traffic.</body></html>
        """
        transport.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/html; charset=utf-8"]
            )!
            return (Data(googleSorryHTML.utf8), response)
        }

        let provider = GoogleWebTranslationProvider(transport: transport)
        do {
            _ = try await provider.translate(TranslationRequest(text: "hi", sourceLanguage: .en, targetLanguage: .zhHans))
            XCTFail("Expected rateLimited error")
        } catch let error as TranslationError {
            XCTAssertEqual(error, .rateLimited(engine: .googleWeb))
            let description = error.localizedDescription
            XCTAssertTrue(description.contains("429"))
            XCTAssertFalse(description.lowercased().contains("<html"))
            XCTAssertFalse(description.contains("Sorry..."))
        }

        let proxy503HTML = "<!DOCTYPE html><html><body><h1>503 Service Unavailable</h1></body></html>"
        transport.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 503,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/html; charset=utf-8"]
            )!
            return (Data(proxy503HTML.utf8), response)
        }
        do {
            _ = try await provider.translate(TranslationRequest(text: "hi", sourceLanguage: .en, targetLanguage: .zhHans))
            XCTFail("Expected serverError")
        } catch let error as TranslationError {
            if case .serverError(let code, let message) = error {
                XCTAssertEqual(code, 503)
                XCTAssertFalse(message.lowercased().contains("<html"))
                XCTAssertFalse(message.lowercased().contains("<!doctype"))
                XCTAssertFalse(message.isEmpty)
            } else {
                XCTFail("Expected .serverError(503, ...), got \(error)")
            }
        }

        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            return (Data("{\"error\":\"Backend failure\"}".utf8), response)
        }
        do {
            _ = try await provider.translate(TranslationRequest(text: "hi", sourceLanguage: .en, targetLanguage: .zhHans))
            XCTFail("Expected serverError")
        } catch let error as TranslationError {
            XCTAssertEqual(error, .serverError(statusCode: 500, message: "Backend failure"))
        }
    }

    func testGoogleWebJoinsMultipleSentencesAndReportsHTTPErrors() async throws {
        let transport = MockHTTPTransport()
        let multiSentence = """
        [
          [
            ["第一句。", "First sentence.", null, null, 1],
            ["第二句。", "Second sentence.", null, null, 1]
          ],
          null,
          "en"
        ]
        """
        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(multiSentence.utf8), response)
        }
        let provider = GoogleWebTranslationProvider(transport: transport)
        let joined = try await provider.translate(TranslationRequest(
            text: "First sentence. Second sentence.",
            sourceLanguage: .en,
            targetLanguage: .zhHans
        ))
        XCTAssertEqual(joined.translatedText, "第一句。第二句。")

        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
            return (Data("{\"error\":\"Rate limit exceeded\"}".utf8), response)
        }
        do {
            _ = try await provider.translate(TranslationRequest(text: "hi", sourceLanguage: .en, targetLanguage: .zhHans))
            XCTFail("Expected rateLimited error")
        } catch let error as TranslationError {
            XCTAssertEqual(error, .rateLimited(engine: .googleWeb))
        }
    }

    // MARK: - OpenAI-Compatible Provider

    func testOpenAIRequiresAPIKeyForRemoteButAllowsLocalhostWithoutKey() throws {
        let provider = OpenAITranslationProvider()
        let req = TranslationRequest(text: "Hello", sourceLanguage: .en, targetLanguage: .zhHans)

        XCTAssertThrowsError(try provider.buildRequest(
            for: req,
            config: OpenAITranslationConfig(baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
            apiKey: nil,
            stream: true
        )) { error in
            XCTAssertEqual(error as? TranslationError, .missingAPIKey)
        }

        let localRequest = try provider.buildRequest(
            for: req,
            config: OpenAITranslationConfig(baseURL: "http://localhost:11434/v1", model: "qwen2.5:7b"),
            apiKey: nil,
            stream: true
        )
        XCTAssertEqual(localRequest.url?.absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertNil(localRequest.value(forHTTPHeaderField: "Authorization"))
    }

    func testOpenAIStreamingReceivesDeltasIgnoresReasoningAndStopsAtDone() async throws {
        let streamingTransport = MockStreamingTransport()
        streamingTransport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, [
                ": keep-alive",
                "",
                "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"thinking...\"}}]}",
                "data: {\"choices\":[{\"delta\":{\"content\":\"最终\"}}]}",
                "data:{\"choices\":[{\"delta\":{\"content\":\"一致性\"}}]}",
                "data: [DONE]",
                "data: {\"choices\":[{\"delta\":{\"content\":\"should-not-append\"}}]}",
            ])
        }

        let provider = OpenAITranslationProvider(streamingTransport: streamingTransport)
        let collector = DeltaCollector()
        let result = try await provider.translate(
            TranslationRequest(text: "Eventual consistency", sourceLanguage: .en, targetLanguage: .zhHans),
            config: OpenAITranslationConfig(baseURL: "https://api.deepseek.com", model: "deepseek-chat", streaming: true),
            apiKey: "sk-live-secret",
            onDelta: { chunk in await collector.append(chunk) }
        )

        let deltas = await collector.chunks
        XCTAssertEqual(deltas, ["最终", "一致性"])
        XCTAssertEqual(result.translatedText, "最终一致性")
        XCTAssertEqual(result.engineLabel, "deepseek-chat")

        let sent = try XCTUnwrap(streamingTransport.capturedRequests.first)
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Authorization"), "Bearer sk-live-secret")
        XCTAssertEqual(sent.url?.absoluteString, "https://api.deepseek.com/v1/chat/completions")
    }

    func testOpenAIStreamingFallsBackGracefullyWhenProxyReturnsPlainJSON() async throws {
        let streamingTransport = MockStreamingTransport()
        streamingTransport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, [
                "{\"choices\":[{\"message\":{\"content\":\"代理直接返回\"}}]}"
            ])
        }

        let provider = OpenAITranslationProvider(streamingTransport: streamingTransport)
        let collector = DeltaCollector()
        let result = try await provider.translate(
            TranslationRequest(text: "Proxy direct return", sourceLanguage: .en, targetLanguage: .zhHans),
            config: OpenAITranslationConfig(streaming: true),
            apiKey: "sk-key",
            onDelta: { chunk in await collector.append(chunk) }
        )

        let deltas = await collector.chunks
        XCTAssertEqual(deltas, ["代理直接返回"])
        XCTAssertEqual(result.translatedText, "代理直接返回")
    }

    func testOpenAINonStreamingAndCustomPromptFormatting() async throws {
        let transport = MockHTTPTransport()
        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let json = "{\"choices\":[{\"message\":{\"content\":\"你好世界\"}}]}"
            return (Data(json.utf8), response)
        }

        let provider = OpenAITranslationProvider(transport: transport)
        let config = OpenAITranslationConfig(
            baseURL: "https://api.openai.com/v1",
            model: "gpt-4o-mini",
            systemPrompt: "Translate from {source_lang} to {target_lang}.",
            temperature: 0.1,
            streaming: false
        )
        let request = TranslationRequest(text: "Hello world", sourceLanguage: .en, targetLanguage: .zhHans)
        let messages = OpenAITranslationProvider.buildMessages(for: request, config: config)
        XCTAssertEqual(messages[0]["content"], "Translate from English to Simplified Chinese.")
        XCTAssertEqual(messages[1]["content"], "Hello world")

        let noPlaceholder = OpenAITranslationConfig(systemPrompt: "Be concise.")
        let fallbackMessages = OpenAITranslationProvider.buildMessages(for: request, config: noPlaceholder)
        XCTAssertTrue(fallbackMessages[1]["content"]?.contains("Target language: Simplified Chinese") == true)

        let result = try await provider.translate(request, config: config, apiKey: "sk-key")
        XCTAssertEqual(result.translatedText, "你好世界")
    }

    func testOpenAIAPIErrorMessageExtraction() {
        let openAIError = Data("{\"error\":{\"message\":\"Invalid API key provided\"}}".utf8)
        XCTAssertEqual(
            OpenAITranslationProvider.extractAPIErrorMessage(from: openAIError, statusCode: 401),
            "Invalid API key provided"
        )
        let stringError = Data("{\"error\":\"Quota exceeded\"}".utf8)
        XCTAssertEqual(
            OpenAITranslationProvider.extractAPIErrorMessage(from: stringError, statusCode: 429),
            "Quota exceeded"
        )
        let messageError = Data("{\"message\":\"Upstream unavailable\"}".utf8)
        XCTAssertEqual(
            OpenAITranslationProvider.extractAPIErrorMessage(from: messageError, statusCode: 503),
            "Upstream unavailable"
        )
    }

    func testOpenAIWordLookupPromptAndNonStreamingErrorHandling() async throws {
        let wordRequest = TranslationRequest(
            text: "idempotent",
            sourceLanguage: .en,
            targetLanguage: .zhHans,
            isWordLookup: true
        )
        let wordMessages = OpenAITranslationProvider.buildMessages(for: wordRequest, config: .defaults)
        XCTAssertTrue(wordMessages[0]["content"]?.contains("dictionary") == true)

        let transport = MockHTTPTransport()
        transport.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (Data("{\"error\":{\"message\":\"Bad key\"}}".utf8), response)
        }
        let provider = OpenAITranslationProvider(transport: transport)
        do {
            _ = try await provider.translate(
                wordRequest,
                config: OpenAITranslationConfig(streaming: false),
                apiKey: "sk-bad"
            )
            XCTFail("Expected HTTP 401 serverError")
        } catch let error as TranslationError {
            XCTAssertEqual(error, .serverError(statusCode: 401, message: "Bad key"))
        }
    }

    // MARK: - TranslationService & SystemDictionary Formatting

    func testTranslationServiceRoutesEnginesEnforcesBoundsAndTestsConnection() async throws {
        let http = MockHTTPTransport()
        let streaming = MockStreamingTransport()
        let secretStore = InMemoryTranslationSecretStore(initialAPIKey: "sk-test")
        let dictionary = MockSystemDictionary(entries: ["cache": "n. 高速缓存"])

        http.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if urlStr.contains("translate.google.com") {
                return (Data("{\"sentences\":[{\"trans\":\"缓存\",\"orig\":\"cache\"}],\"src\":\"en\"}".utf8), response)
            }
            return (Data("{\"choices\":[{\"message\":{\"content\":\"你好\"}}]}".utf8), response)
        }
        streaming.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, [
                "data: {\"choices\":[{\"delta\":{\"content\":\"缓存（AI）\"}}]}",
                "data: [DONE]",
            ])
        }

        let service = TranslationService(
            googleProvider: GoogleWebTranslationProvider(transport: http),
            openAIProvider: OpenAITranslationProvider(transport: http, streamingTransport: streaming),
            secretStore: secretStore,
            dictionaryService: dictionary
        )

        // Dictionary lookup honors toggle
        XCTAssertEqual(service.lookupSystemDictionary(for: "cache", enabled: true)?.definition, "n. 高速缓存")
        XCTAssertNil(service.lookupSystemDictionary(for: "cache", enabled: false))

        // Empty and too-long validation
        do {
            _ = try await service.translate(text: "   ", sourcePreference: .auto, targetPreference: .auto, settings: .defaults)
            XCTFail("Expected emptyText error")
        } catch let err as TranslationError {
            XCTAssertEqual(err, .emptyText)
        }
        do {
            _ = try await service.translate(
                text: String(repeating: "a", count: TranslationRequest.maxCharacterCount + 1),
                sourcePreference: .auto,
                targetPreference: .auto,
                settings: .defaults
            )
            XCTFail("Expected textTooLong error")
        } catch let err as TranslationError {
            XCTAssertEqual(err, .textTooLong(TranslationRequest.maxCharacterCount))
        }

        // Google route
        let googleRes = try await service.translate(
            text: "cache",
            sourcePreference: .auto,
            targetPreference: .auto,
            engineOverride: .googleWeb,
            settings: .defaults
        )
        XCTAssertEqual(googleRes.translatedText, "缓存")
        XCTAssertEqual(googleRes.engine, .googleWeb)

        // OpenAI streaming route
        let llmRes = try await service.translate(
            text: "cache",
            sourcePreference: .auto,
            targetPreference: .auto,
            engineOverride: .openAICompatible,
            settings: .defaults,
            onDelta: { _ in }
        )
        XCTAssertEqual(llmRes.translatedText, "缓存（AI）")
        XCTAssertEqual(llmRes.engine, .openAICompatible)

        // Connection test
        let probe = try await service.testOpenAIConnection(config: .defaults, apiKeyOverride: "sk-override")
        XCTAssertEqual(probe.output, "你好")
        XCTAssertGreaterThanOrEqual(probe.latencyMs, 1)
    }

    func testSystemDictionaryFormatsAndTruncatesLongDefinitions() {
        let messy = "  word  \r\n\r\n  noun \n   definition line  \n\n"
        XCTAssertEqual(SystemDictionaryService.formatDefinition(messy), "word\nnoun\ndefinition line")

        let huge = String(repeating: "x", count: SystemDictionaryService.maxDefinitionLength + 100)
        let truncated = SystemDictionaryService.formatDefinition(huge)
        XCTAssertEqual(truncated.count, SystemDictionaryService.maxDefinitionLength + 1)
        XCTAssertTrue(truncated.hasSuffix("…"))

        // Sentences bypass DCSCopyTextDefinition entirely.
        let service = SystemDictionaryService()
        XCTAssertNil(service.lookup("This is definitely a full sentence that should skip dictionary lookup."))
    }
}

private actor DeltaCollector {
    private(set) var chunks: [String] = []
    func append(_ chunk: String) {
        chunks.append(chunk)
    }
}
