import Foundation
import NaturalLanguage

protocol LanguageDetecting: Sendable {
    func detectLanguage(for text: String) -> TranslationLanguage?
}

struct ResolvedLanguagePair: Equatable, Sendable {
    let detectedSource: TranslationLanguage?
    let effectiveSource: TranslationLanguage
    let effectiveTarget: TranslationLanguage
}

/// Offline language detector powered by Apple's NaturalLanguage framework with
/// script heuristics for very short inputs where NLLanguageRecognizer can be uncertain.
struct NaturalLanguageDetector: LanguageDetecting {
    func detectLanguage(for text: String) -> TranslationLanguage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Script-specific fast path for unambiguous Japanese kana / Korean Hangul.
        if containsKana(trimmed) {
            return .ja
        }
        if containsHangul(trimmed) {
            return .ko
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        if let dominant = recognizer.dominantLanguage,
           let mapped = map(dominant) {
            let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
            let confidence = hypotheses[dominant] ?? 0
            if confidence >= 0.45 || trimmed.count >= 12 {
                if mapped == .zhHant && !containsTraditionalSpecificHan(trimmed) {
                    return .zhHans
                }
                return mapped
            }
        }

        // Fallback heuristics for short words/acronyms (e.g. "UI", "你好", "cache").
        if containsHan(trimmed) {
            return containsTraditionalSpecificHan(trimmed) ? .zhHant : .zhHans
        }
        if containsCyrillic(trimmed) {
            return .ru
        }
        if containsASCIILetter(trimmed) {
            return .en
        }
        return nil
    }

    /// Resolves source and target languages using Bob-style primary/secondary rules:
    /// - If target is `.auto`, text in `primary` translates to `secondary`,
    ///   while text in any other language translates to `primary`.
    /// - If the user explicitly picked a concrete target, respect it.
    static func resolveLanguages(
        text: String,
        sourcePreference: TranslationLanguage,
        targetPreference: TranslationLanguage,
        primary: TranslationLanguage,
        secondary: TranslationLanguage,
        detector: LanguageDetecting = NaturalLanguageDetector()
    ) -> ResolvedLanguagePair {
        let detected = sourcePreference.isConcrete ? sourcePreference : detector.detectLanguage(for: text)
        let effectiveSource = sourcePreference.isConcrete ? sourcePreference : (detected ?? .auto)

        if targetPreference.isConcrete {
            return ResolvedLanguagePair(
                detectedSource: detected,
                effectiveSource: effectiveSource,
                effectiveTarget: targetPreference
            )
        }

        let resolvedTarget: TranslationLanguage
        if let detected {
            if matchesPrimary(detected: detected, primary: primary, secondary: secondary) {
                resolvedTarget = secondary
            } else {
                resolvedTarget = primary
            }
        } else {
            resolvedTarget = primary
        }

        return ResolvedLanguagePair(
            detectedSource: detected,
            effectiveSource: effectiveSource,
            effectiveTarget: resolvedTarget
        )
    }

    /// Determines whether an input should also trigger word-oriented prompts & system dictionary lookup.
    static func isLikelyWordOrShortPhrase(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 48, !trimmed.contains("\n") else {
            return false
        }
        // Reject strings that look like full sentences with ending punctuation.
        let sentencePunctuation = CharacterSet(charactersIn: ".?!。？！;；:：,，")
        if trimmed.unicodeScalars.contains(where: { sentencePunctuation.contains($0) }) {
            return false
        }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        if words.count > 3 {
            return false
        }
        // For CJK without spaces, treat up to 6 characters as a word/idiom lookup.
        if words.count == 1 && containsHan(trimmed) {
            return trimmed.count <= 6
        }
        return true
    }

    private static func matchesPrimary(
        detected: TranslationLanguage,
        primary: TranslationLanguage,
        secondary: TranslationLanguage
    ) -> Bool {
        if detected == primary { return true }
        // Treat Simplified and Traditional Chinese as the same family when the user's
        // secondary language is not the other Chinese variant (e.g. zh-Hans <-> en).
        let isChinesePair = (detected == .zhHans || detected == .zhHant)
            && (primary == .zhHans || primary == .zhHant)
            && !(secondary == .zhHans || secondary == .zhHant)
        return isChinesePair
    }

    private func map(_ nlLanguage: NLLanguage) -> TranslationLanguage? {
        switch nlLanguage {
        case .simplifiedChinese: return .zhHans
        case .traditionalChinese: return .zhHant
        case .english: return .en
        case .japanese: return .ja
        case .korean: return .ko
        case .french: return .fr
        case .german: return .de
        case .spanish: return .es
        case .russian: return .ru
        default: return nil
        }
    }

    private func containsKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3040...0x309F).contains(scalar.value) || (0x30A0...0x30FF).contains(scalar.value)
        }
    }

    private func containsHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0xAC00...0xD7AF).contains(scalar.value) || (0x1100...0x11FF).contains(scalar.value)
        }
    }

    private static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    private func containsHan(_ text: String) -> Bool {
        Self.containsHan(text)
    }

    private func containsTraditionalSpecificHan(_ text: String) -> Bool {
        guard let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) else {
            return false
        }
        return simplified != text
    }

    private func containsCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0400...0x04FF).contains(scalar.value)
        }
    }

    private func containsASCIILetter(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
        }
    }
}
