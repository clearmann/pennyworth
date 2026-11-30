import Foundation

protocol HTTPStreamingTransporting: Sendable {
    func streamLines(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>)
}

/// Native URLSession streaming line reader for Server-Sent Events (SSE).
final class URLSessionHTTPStreamingTransport: HTTPStreamingTransporting {
    private static let maxErrorBodyBytes = 64 * 1024
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func streamLines(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationError.invalidResponse("Non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            var errorData = Data()
            for try await byte in bytes {
                errorData.append(byte)
                if errorData.count >= Self.maxErrorBodyBytes { break }
            }
            let message = OpenAITranslationProvider.extractAPIErrorMessage(from: errorData, statusCode: http.statusCode)
            throw TranslationError.serverError(statusCode: http.statusCode, message: message)
        }

        let stream = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
        return (http, stream)
    }
}

/// OpenAI-compatible Chat Completions translation provider with SSE streaming support.
final class OpenAITranslationProvider: Sendable {
    private let transport: HTTPTransporting
    private let streamingTransport: HTTPStreamingTransporting

    init(
        transport: HTTPTransporting = URLSessionHTTPTransport(),
        streamingTransport: HTTPStreamingTransporting = URLSessionHTTPStreamingTransport()
    ) {
        self.transport = transport
        self.streamingTransport = streamingTransport
    }

    func buildRequest(
        for request: TranslationRequest,
        config: OpenAITranslationConfig,
        apiKey: String?,
        stream: Bool
    ) throws -> URLRequest {
        let trimmed = config.trimmed
        guard let url = trimmed.resolvedChatCompletionsURL() else {
            throw TranslationError.invalidEndpoint(trimmed.baseURL)
        }
        guard !trimmed.model.isEmpty else {
            throw TranslationError.missingModel
        }
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedKey.isEmpty && !trimmed.isLocalEndpoint {
            throw TranslationError.missingAPIKey
        }

        let messages = Self.buildMessages(for: request, config: trimmed)
        let body: [String: Any] = [
            "model": trimmed.model,
            "temperature": trimmed.temperature,
            "stream": stream,
            "messages": messages,
        ]
        let payload = try JSONSerialization.data(withJSONObject: body)

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.httpBody = payload
        urlRequest.timeoutInterval = 45
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        if !trimmedKey.isEmpty {
            urlRequest.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        return urlRequest
    }

    func translate(
        _ request: TranslationRequest,
        config: OpenAITranslationConfig,
        apiKey: String?,
        onDelta: (@Sendable (String) async -> Void)? = nil
    ) async throws -> TranslationResult {
        let trimmed = config.trimmed
        if trimmed.streaming && onDelta != nil {
            return try await translateStreaming(request, config: trimmed, apiKey: apiKey, onDelta: onDelta!)
        }
        return try await translateNonStreaming(request, config: trimmed, apiKey: apiKey)
    }

    private func translateNonStreaming(
        _ request: TranslationRequest,
        config: OpenAITranslationConfig,
        apiKey: String?
    ) async throws -> TranslationResult {
        let urlRequest = try buildRequest(for: request, config: config, apiKey: apiKey, stream: false)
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
            let message = Self.extractAPIErrorMessage(from: data, statusCode: response.statusCode)
            throw TranslationError.serverError(statusCode: response.statusCode, message: message)
        }

        let content = try Self.parseNonStreamingResponse(data: data)
        return TranslationResult(
            translatedText: content,
            detectedSourceLanguage: request.sourceLanguage.isConcrete ? request.sourceLanguage : nil,
            targetLanguage: request.targetLanguage,
            engine: .openAICompatible,
            engineLabel: config.model
        )
    }

    private func translateStreaming(
        _ request: TranslationRequest,
        config: OpenAITranslationConfig,
        apiKey: String?,
        onDelta: @Sendable (String) async -> Void
    ) async throws -> TranslationResult {
        let urlRequest = try buildRequest(for: request, config: config, apiKey: apiKey, stream: true)
        let lines: AsyncThrowingStream<String, Error>
        do {
            (_, lines) = try await streamingTransport.streamLines(urlRequest)
        } catch let error as TranslationError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranslationError.networkFailure(error.localizedDescription)
        }

        var accumulated = ""
        var rawNonSSELines: [String] = []
        var sawSSEDataLine = false

        do {
            streamLoop: for try await line in lines {
                try Task.checkCancellation()
                let parsed = Self.parseSSELine(line)
                switch parsed {
                case .ignore:
                    let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !sawSSEDataLine, !trimmedLine.isEmpty, !trimmedLine.hasPrefix(":") {
                        rawNonSSELines.append(trimmedLine)
                    }
                case .done:
                    sawSSEDataLine = true
                    break streamLoop
                case .delta(let chunk):
                    sawSSEDataLine = true
                    accumulated += chunk
                    await onDelta(chunk)
                }
            }
        } catch let error as TranslationError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranslationError.networkFailure(error.localizedDescription)
        }

        // Some OpenAI-compatible gateways ignore `stream: true` and return a standard JSON response.
        if !sawSSEDataLine && !rawNonSSELines.isEmpty {
            let fallbackData = Data(rawNonSSELines.joined(separator: "\n").utf8)
            if let fallbackContent = try? Self.parseNonStreamingResponse(data: fallbackData) {
                accumulated = fallbackContent
                await onDelta(fallbackContent)
            }
        }

        let finalText = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            throw TranslationError.invalidResponse("Empty streaming completion")
        }

        return TranslationResult(
            translatedText: finalText,
            detectedSourceLanguage: request.sourceLanguage.isConcrete ? request.sourceLanguage : nil,
            targetLanguage: request.targetLanguage,
            engine: .openAICompatible,
            engineLabel: config.model
        )
    }

    // MARK: - Prompt & Response Parsing (pure helpers for unit testing)

    static func buildMessages(for request: TranslationRequest, config: OpenAITranslationConfig) -> [[String: String]] {
        let sourceName = request.sourceLanguage.promptName
        let targetName = request.targetLanguage.promptName
        let custom = config.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        let systemPrompt: String
        let userContent: String
        if !custom.isEmpty {
            systemPrompt = custom
                .replacingOccurrences(of: "{source_lang}", with: sourceName)
                .replacingOccurrences(of: "{target_lang}", with: targetName)
            if custom.contains("{target_lang}") {
                userContent = request.text
            } else {
                userContent = "Target language: \(targetName)\n\n\(request.text)"
            }
        } else if request.isWordLookup {
            systemPrompt = """
            You are a concise bilingual dictionary and technical translator. Translate the given word or short phrase into \(targetName). \
            Output the phonetic transcription (if applicable), part-of-speech definitions, and one short natural example sentence with translation. \
            Keep the formatting clean and compact with no introductory chatter.
            """
            userContent = request.text
        } else {
            systemPrompt = """
            You are a professional translator. Translate the user's text faithfully and naturally into \(targetName). \
            Preserve technical terms, code snippets, markdown, and paragraph line breaks. \
            Output ONLY the translated text without explanations or quotation marks.
            """
            userContent = request.text
        }

        return [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": userContent],
        ]
    }

    enum SSEParseOutcome: Equatable {
        case ignore
        case done
        case delta(String)
    }

    static func parseSSELine(_ line: String) -> SSEParseOutcome {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return .ignore }
        let payload = trimmed.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard !payload.isEmpty,
              let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            return .ignore
        }
        if let delta = first["delta"] as? [String: Any],
           let content = delta["content"] as? String,
           !content.isEmpty {
            return .delta(content)
        }
        if let message = first["message"] as? [String: Any],
           let content = message["content"] as? String,
           !content.isEmpty {
            return .delta(content)
        }
        return .ignore
    }

    static func parseNonStreamingResponse(data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationError.invalidResponse("Missing choices[0].message.content")
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TranslationError.invalidResponse("Empty completion content")
        }
        return trimmed
    }

    static func extractAPIErrorMessage(from data: Data, statusCode: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorDict = json["error"] as? [String: Any],
               let message = errorDict["message"] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return message.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let errorText = json["error"] as? String,
               !errorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let message = json["message"] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return message.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return UploadResponseHelper.extractErrorMessage(from: data, statusCode: statusCode)
    }
}
