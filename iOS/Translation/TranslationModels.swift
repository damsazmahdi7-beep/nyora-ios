import Foundation
import SwiftUI

/// Pipeline stages, mirroring nyora-android's `TranslationState`.
enum TranslationState: Int, Comparable {
    case translating = 0   // OCR found, awaiting machine translation
    case mt = 1            // machine-translated (fast layer)
    case refined = 2       // Apple Intelligence polished (refine layer)

    static func < (a: TranslationState, b: TranslationState) -> Bool { a.rawValue < b.rawValue }
}

/// One translated speech bubble. Bounding box is in image-pixel coords, top-left origin.
struct TranslatedBlock: Identifiable {
    let id: String
    let originalText: String
    var translatedText: String
    let boundingBox: CGRect
    var state: TranslationState
    var backgroundColor: Color
}

/// Which backend performs the actual translation of the merged OCR bubbles.
/// Mirrors the macApp's translation engine choice.
enum TranslationEngine: String, CaseIterable, Identifiable {
    /// Free, no-key unofficial Google Translate endpoint (the current default).
    case google
    /// On-device Apple Intelligence (FoundationModels, iOS 26+). No key, no network.
    case appleIntelligence
    /// Bring-your-own-key: any OpenAI-compatible /chat/completions endpoint.
    case byok

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .google: return "Google (free)"
        case .appleIntelligence: return "Apple Intelligence"
        case .byok: return "Custom (API key)"
        }
    }
}

// MARK: - LLM request / response models (BYOK, OpenAI-compatible)

struct ChatMessage: Codable {
    let role: String
    let content: String
}

struct ResponseFormat: Codable {
    let type: String
}

struct ChatRequest: Codable {
    let model: String
    let messages: [ChatMessage]
    let temperature: Float
    let response_format: ResponseFormat?

    init(model: String, messages: [ChatMessage], temperature: Float = 0.3, response_format: ResponseFormat? = nil) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.response_format = response_format
    }
}

struct ChatResponse: Codable {
    struct Choice: Codable { let message: ChatMessage }
    let choices: [Choice]
}

struct DialogueBlock: Codable {
    let id: String
    let original: String
    var mt_draft: String
}

struct ChapterTranslationRequest: Codable {
    let context: String
    let source_lang: String
    let target_lang: String
    let dialogues: [DialogueBlock]
    let glossary: [String: String]
    let previous_dialogue: [String]

    init(source_lang: String, target_lang: String, dialogues: [DialogueBlock], glossary: [String: String] = [:], previousDialogue: [String] = []) {
        self.context = "Manga Chapter Translation"
        self.source_lang = source_lang
        self.target_lang = target_lang
        self.dialogues = dialogues
        self.glossary = glossary
        self.previous_dialogue = previousDialogue
    }
}

struct ChapterTranslationResponse: Codable {
    struct TranslatedDialogue: Codable {
        let id: String
        let translated: String
    }
    let reasoning: String?
    let translations: [TranslatedDialogue]
    let glossary: [String: String]?
}

/// Language config shared by the OCR + MT layers. Mirrors the Android language maps.
enum TranslationConfig {
    static let supportedLanguages = [
        "AUTO", "English", "Japanese", "Chinese", "Korean",
        "Spanish", "French", "German", "Portuguese", "Italian",
        "Russian", "Arabic", "Hindi", "Turkish", "Vietnamese",
        "Polish", "Dutch", "Thai", "Indonesian", "Persian",
    ]

    /// The MT **source** code for a page: the reader's source-language setting
    /// when it names a language, otherwise the script OCR actually read.
    ///
    /// Returned as a bare code (`ja`/`ko`/`zh`/`en`) rather than a Google code,
    /// because `MTPolish` keys its Japanese- and Korean-only rules off it;
    /// `GoogleTranslate` maps it to the endpoint's own codes.
    static func mtSourceCode(for lang: String, detected: String) -> String {
        switch lang.lowercased() {
        case "japanese", "ja": return "ja"
        case "korean", "ko": return "ko"
        case "chinese", "zh": return "zh"
        case "english", "en": return "en"
        case "auto", "": return detected.isEmpty ? "auto" : detected
        default: return googleLangCode(for: lang)
        }
    }

    /// Google Translate target code for a display language name.
    static func googleLangCode(for lang: String) -> String {
        switch lang.lowercased() {
        case "english": return "en"
        case "japanese": return "ja"
        case "chinese": return "zh-CN"
        case "korean": return "ko"
        case "spanish": return "es"
        case "french": return "fr"
        case "german": return "de"
        case "portuguese": return "pt"
        case "italian": return "it"
        case "russian": return "ru"
        case "arabic": return "ar"
        case "persian", "farsi", "fa": return "fa"
        case "hindi": return "hi"
        case "turkish": return "tr"
        case "vietnamese": return "vi"
        case "polish": return "pl"
        case "dutch": return "nl"
        case "thai": return "th"
        case "indonesian": return "id"
        default: return "en"
        }
    }
}


// Keep joiners (especially Persian half-spaces), digits and punctuation intact.
enum PersianTranslation {
    static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func glossary(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.components(separatedBy: .newlines).prefix(200) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let translation = normalize(String(parts[1]))
            if !name.isEmpty, !translation.isEmpty, name.count <= 80, translation.count <= 80 {
                result[name] = translation
            }
        }
        return result
    }

    static func isRTL(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0600...0x08FF).contains($0.value) || (0xFB50...0xFDFF).contains($0.value) }
    }
}
