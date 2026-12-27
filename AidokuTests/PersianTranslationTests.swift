import Foundation
import Testing
@testable import Aidoku

@Suite("Persian manga translation")
struct PersianTranslationTests {
    @Test func languageAndNormalization() {
        #expect(TranslationConfig.supportedLanguages.contains("Persian"))
        #expect(TranslationConfig.googleLangCode(for: "Persian") == "fa")
        #expect(PersianTranslation.normalize("  مي‌روم، كتاب  ") == "می‌روم، کتاب")
        #expect(PersianTranslation.isRTL("سلام Naruto!"))
        #expect(!PersianTranslation.isRTL("English"))
    }

    @Test func glossaryInput() {
        let parsed = PersianTranslation.glossary("Naruto = ناروتو\nSasuke=ساسوكه\nignored\n=invalid")
        #expect(parsed == ["Naruto": "ناروتو", "Sasuke": "ساسوکه"])
    }

    @Test func separatesAdjacentBubblesAndJoinsLines() {
        let translator = MangaTranslator()
        let result = translator.mergeBlocksIntoBubbles([
            .init(text: "I can", boundingBox: CGRect(x: 10, y: 10, width: 55, height: 12)),
            .init(text: "help you.", boundingBox: CGRect(x: 9, y: 25, width: 62, height: 12)),
            .init(text: "Thanks!", boundingBox: CGRect(x: 110, y: 10, width: 55, height: 12))
        ], language: "en")
        #expect(result.count == 2)
        #expect(result.contains { $0.text == "I can help you." })
        #expect(result.contains { $0.text == "Thanks!" })
    }

    @Test func ordersVerticalJapanese() {
        let translator = MangaTranslator()
        let result = translator.mergeBlocksIntoBubbles([
            .init(text: "世界", boundingBox: CGRect(x: 10, y: 10, width: 12, height: 45)),
            .init(text: "こんにちは", boundingBox: CGRect(x: 28, y: 10, width: 12, height: 45))
        ], language: "ja")
        #expect(result.count == 1)
        #expect(result.first?.text == "こんにちは世界")
    }
}
