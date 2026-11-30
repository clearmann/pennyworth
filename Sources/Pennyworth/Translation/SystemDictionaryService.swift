import CoreServices
import Foundation

protocol SystemDictionaryLookingUp: Sendable {
    func lookup(_ text: String) -> SystemDictionaryEntry?
}

/// Zero-latency offline dictionary lookup backed by macOS CoreServices Dictionary Services.
struct SystemDictionaryService: SystemDictionaryLookingUp {
    static let maxDefinitionLength = 1_800

    func lookup(_ text: String) -> SystemDictionaryEntry? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard NaturalLanguageDetector.isLikelyWordOrShortPhrase(trimmed) else {
            return nil
        }

        let nsText = trimmed as NSString
        let range = CFRange(location: 0, length: nsText.length)
        guard let raw = DCSCopyTextDefinition(nil, nsText, range)?.takeRetainedValue() as String? else {
            return nil
        }

        let cleaned = Self.formatDefinition(raw)
        guard !cleaned.isEmpty else { return nil }
        return SystemDictionaryEntry(term: trimmed, definition: cleaned)
    }

    static func formatDefinition(_ raw: String) -> String {
        let normalizedLineEndings = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalizedLineEndings
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.joined(separator: "\n")
        guard joined.count > maxDefinitionLength else { return joined }
        return String(joined.prefix(maxDefinitionLength)) + "…"
    }
}
