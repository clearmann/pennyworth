import AVFoundation
import Foundation

@MainActor protocol TextSpeaking: AnyObject {
    var activeTag: String? { get }
    var onStateChanged: ((String?) -> Void)? { get set }
    func toggleSpeak(_ text: String, language: TranslationLanguage, tag: String)
    func stop()
}

/// Offline text-to-speech engine backed by macOS AVSpeechSynthesizer.
@MainActor final class SystemSpeechSynthesizer: NSObject, TextSpeaking, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private(set) var activeTag: String?
    var onStateChanged: ((String?) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggleSpeak(_ text: String, language: TranslationLanguage, tag: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if activeTag == tag {
            stop()
            return
        }
        guard !trimmed.isEmpty else {
            stop()
            return
        }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechVoiceCode)
        activeTag = tag
        onStateChanged?(tag)
        synthesizer.speak(utterance)
    }

    func stop() {
        let wasActive = activeTag != nil
        activeTag = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if wasActive {
            onStateChanged?(nil)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.activeTag = nil
            self?.onStateChanged?(nil)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            // Only clear if stop() wasn't immediately followed by a fresh speak().
            if !synthesizer.isSpeaking {
                self?.activeTag = nil
                self?.onStateChanged?(nil)
            }
        }
    }
}
