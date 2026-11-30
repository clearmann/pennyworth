import Foundation

/// Keyless Google Translate web endpoint provider (`translate.googleapis.com`).
final class GoogleWebTranslationProvider: Sendable {
    private static let endpoint = "https://translate.googleapis.com/translate_a/single"
    private let transport: HTTPTransporting

    init(transport: HTTPTransporting = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    func buildRequest(for request: TranslationRequest) throws -> URLRequest {
        var components = URLComponents(string: Self.endpoint)
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: request.sourceLanguage.googleCode),
            URLQueryItem(name: "tl", value: request.targetLanguage.googleCode),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "dt", value: "bd"),
            URLQueryItem(name: "dt", value: "rm"),
            URLQueryItem(name: "q", value: request.text),
        ]
        guard let url = components?.url else {
            throw TranslationError.invalidEndpoint(Self.endpoint)
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.timeoutInterval = 15
        urlRequest.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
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

        guard (200..<300).contains(response.statusCode) else {
            let message = UploadResponseHelper.extractErrorMessage(from: data, statusCode: response.statusCode)
            throw TranslationError.serverError(statusCode: response.statusCode, message: message)
        }

        return try Self.parseResponse(data: data, targetLanguage: request.targetLanguage)
    }

    static func parseResponse(data: Data, targetLanguage: TranslationLanguage) throws -> TranslationResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              !root.isEmpty else {
            throw TranslationError.invalidResponse("Unexpected Google Translate payload")
        }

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
        if root.count > 2, let sourceCode = root[2] as? String {
            detectedSource = TranslationLanguage.fromGoogleCode(sourceCode)
        }

        let phonetic = sourcePhonetic ?? targetPhonetic
        return TranslationResult(
            translatedText: translatedText,
            detectedSourceLanguage: detectedSource,
            targetLanguage: targetLanguage,
            engine: .googleWeb,
            engineLabel: TranslationEngineKind.googleWeb.shortBadgeTitle,
            phonetic: phonetic,
            dictionaryParts: dictionaryParts
        )
    }
}
