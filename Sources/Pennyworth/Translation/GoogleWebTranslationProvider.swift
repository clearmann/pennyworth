import Foundation

/// Keyless Google Translate web endpoint provider aligned with Easydict's `gtx` path
/// (`translate.google.com/translate_a/single` with `dj=1` structured JSON output).
final class GoogleWebTranslationProvider: Sendable {
    static let baseURL = "https://translate.google.com"
    private static let endpoint = "\(baseURL)/translate_a/single"
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private static let queryComponentAllowed: CharacterSet = {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return allowed
    }()

    private let transport: HTTPTransporting

    init(transport: HTTPTransporting = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    static func percentEncodeQueryComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: queryComponentAllowed) ?? value
    }

    static func encodedQueryString(from items: [(String, String)]) -> String {
        items
            .map { "\(percentEncodeQueryComponent($0.0))=\(percentEncodeQueryComponent($0.1))" }
            .joined(separator: "&")
    }

    func buildRequest(for request: TranslationRequest) throws -> URLRequest {
        var components = URLComponents(string: Self.endpoint)
        var queryItems: [(String, String)] = [
            ("client", "gtx"),
            ("sl", request.sourceLanguage.googleCode),
            ("tl", request.targetLanguage.googleCode),
            ("dt", "t"),
        ]
        if request.isWordLookup {
            queryItems.append(("dt", "bd"))
            queryItems.append(("dt", "rm"))
        }
        queryItems.append(contentsOf: [
            ("dj", "1"),
            ("ie", "UTF-8"),
            ("q", request.text),
        ])
        components?.percentEncodedQuery = Self.encodedQueryString(from: queryItems)
        guard let url = components?.url else {
            throw TranslationError.invalidEndpoint(Self.endpoint)
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.timeoutInterval = 15
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        urlRequest.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        return urlRequest
    }

    func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        let urlRequest = try buildRequest(for: request)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(urlRequest)
        } catch let error as TranslationError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranslationError.networkFailure(error.localizedDescription)
        }

        if response.statusCode == 429 {
            throw TranslationError.rateLimited(engine: .googleWeb)
        }

        guard (200..<300).contains(response.statusCode) else {
            let contentType = response.value(forHTTPHeaderField: "Content-Type")
            let message = UploadResponseHelper.extractErrorMessage(
                from: data,
                statusCode: response.statusCode,
                contentType: contentType
            )
            throw TranslationError.serverError(statusCode: response.statusCode, message: message)
        }

        return try Self.parseResponse(data: data, targetLanguage: request.targetLanguage)
    }

    static func parseResponse(data: Data, targetLanguage: TranslationLanguage) throws -> TranslationResult {
        let jsonObject = try? JSONSerialization.jsonObject(with: data)
        if let dict = jsonObject as? [String: Any] {
            return try parseDictionaryResponse(dict, targetLanguage: targetLanguage)
        }
        if let root = jsonObject as? [Any], !root.isEmpty {
            return try parseLegacyArrayResponse(root, targetLanguage: targetLanguage)
        }
        throw TranslationError.invalidResponse("Unexpected Google Translate payload")
    }

    private static func parseDictionaryResponse(
        _ root: [String: Any],
        targetLanguage: TranslationLanguage
    ) throws -> TranslationResult {
        var translatedChunks: [String] = []
        var sourcePhonetic: String?
        var targetPhonetic: String?

        if let sentences = root["sentences"] as? [[String: Any]] {
            for entry in sentences {
                if let translated = entry["trans"] as? String, !translated.isEmpty {
                    translatedChunks.append(translated)
                }
                if let src = (entry["src_translit"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !src.isEmpty {
                    sourcePhonetic = src
                }
                if let dst = (entry["translit"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !dst.isEmpty {
                    targetPhonetic = dst
                }
            }
        }

        let translatedText = translatedChunks.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translatedText.isEmpty else {
            throw TranslationError.invalidResponse("Empty translation output")
        }

        var dictionaryParts: [TranslationDictionaryPart] = []
        if let dictEntries = root["dict"] as? [[String: Any]] {
            for entry in dictEntries {
                guard let pos = entry["pos"] as? String,
                      let terms = entry["terms"] as? [String],
                      !terms.isEmpty else { continue }
                dictionaryParts.append(TranslationDictionaryPart(partOfSpeech: pos, meanings: terms))
            }
        }

        let detectedSource = extractDetectedLanguage(from: root)
        return TranslationResult(
            translatedText: translatedText,
            detectedSourceLanguage: detectedSource,
            targetLanguage: targetLanguage,
            engine: .googleWeb,
            engineLabel: TranslationEngineKind.googleWeb.shortBadgeTitle,
            phonetic: sourcePhonetic ?? targetPhonetic,
            dictionaryParts: dictionaryParts
        )
    }

    private static func extractDetectedLanguage(from root: [String: Any]) -> TranslationLanguage? {
        if let ldResult = root["ld_result"] as? [String: Any],
           let extended = ldResult["extended_srclangs"] as? [String],
           let refined = extended.last,
           let parsed = TranslationLanguage.fromGoogleCode(refined) {
            return parsed
        }
        if let sourceCode = root["src"] as? String {
            return TranslationLanguage.fromGoogleCode(sourceCode)
        }
        return nil
    }

    private static func parseLegacyArrayResponse(
        _ root: [Any],
        targetLanguage: TranslationLanguage
    ) throws -> TranslationResult {
        var translatedChunks: [String] = []
        var sourcePhonetic: String?
        var targetPhonetic: String?

        if let sentenceEntries = root[0] as? [Any] {
            for entry in sentenceEntries {
                guard let segment = entry as? [Any] else { continue }
                if let translated = segment.first as? String, !translated.isEmpty {
                    translatedChunks.append(translated)
                }
                // Transliteration/phonetic metadata segment: [null, null, targetPhonetic, sourcePhonetic]
                if segment.first is NSNull || segment.first == nil {
                    if segment.count > 3, let src = segment[3] as? String, !src.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sourcePhonetic = src.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if segment.count > 2, let dst = segment[2] as? String, !dst.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        targetPhonetic = dst.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
        }

        let translatedText = translatedChunks.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translatedText.isEmpty else {
            throw TranslationError.invalidResponse("Empty translation output")
        }

        var dictionaryParts: [TranslationDictionaryPart] = []
        if root.count > 1, let dictSections = root[1] as? [Any] {
            for section in dictSections {
                guard let parts = section as? [Any],
                      parts.count >= 2,
                      let pos = parts[0] as? String,
                      let terms = parts[1] as? [String],
                      !terms.isEmpty else { continue }
                dictionaryParts.append(TranslationDictionaryPart(partOfSpeech: pos, meanings: terms))
            }
        }

        var detectedSource: TranslationLanguage?
        if root.count > 8,
           let ldBlock = root[8] as? [Any],
           let extended = ldBlock.last as? [String],
           let refined = extended.first {
            detectedSource = TranslationLanguage.fromGoogleCode(refined)
        }
        if detectedSource == nil, root.count > 2, let sourceCode = root[2] as? String {
            detectedSource = TranslationLanguage.fromGoogleCode(sourceCode)
        }

        return TranslationResult(
            translatedText: translatedText,
            detectedSourceLanguage: detectedSource,
            targetLanguage: targetLanguage,
            engine: .googleWeb,
            engineLabel: TranslationEngineKind.googleWeb.shortBadgeTitle,
            phonetic: sourcePhonetic ?? targetPhonetic,
            dictionaryParts: dictionaryParts
        )
    }
}
