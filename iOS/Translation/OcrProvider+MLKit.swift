//
//  OcrProvider+MLKit.swift
//  Aidoku (iOS)
//
//  Google ML Kit OCR path — mirrors nyora-android's `OcrProvider.runEnsembleOcr`
//  (four parallel recognizers: Japanese, Chinese, Korean, Latin; keep the pass
//  with the most CJK-weighted text). ML Kit's language-specific models read
//  VERTICAL Japanese (tategaki) — which Apple Vision cannot — so this is the
//  real OCR engine on device.
//
//  ML Kit's prebuilt binaries have NO arm64 iOS-Simulator slice, and Xcode 26
//  no longer ships an x86_64 iOS-simulator runtime (so the EXCLUDED_ARCHS +
//  Rosetta trick can't target a simulator here). The file is therefore compiled
//  out on the simulator, where `OcrProvider.runOcr` uses the Apple Vision
//  ensemble; on a real device ML Kit is the OCR engine (it reads tategaki).
//

import CoreGraphics
import Foundation

#if canImport(MLKitTextRecognition) && !targetEnvironment(simulator)

import UIKit
import MLKitVision
import MLKitTextRecognition
import MLKitTextRecognitionJapanese
import MLKitTextRecognitionChinese
import MLKitTextRecognitionKorean

extension OcrProvider {
    /// The recognizers can throw an Objective-C exception if the separately
    /// distributed model bundles were omitted or removed when signing the IPA.
    /// Never initialize ML Kit in that case; OcrProvider then uses Apple Vision.
    static let mlkitAvailable: Bool = {
        let models = [
            "Latin": "tflite_lstm_recognizer_latin_0.3.lstm_model",
            "Chinese": "tflite_lstm_recognizer_zh_0.1.class_lst",
            "Japanese": "tflite_lstm_recognizer_ja_0.1.lstm_model",
            "Korean": "tflite_lstm_recognizer_ko_0.1.lstm_model"
        ]
        return models.allSatisfy { language, model in
            let bundle = Bundle.main.bundleURL.appendingPathComponent("\(language)OCRResources.bundle")
            let files = [model, "tflite_langid.tflite", "rpn_text_detector_mobile_space_to_depth_quantized_v2.tflite"]
            return files.allSatisfy { file in
                let url = bundle.appendingPathComponent(file)
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
                return size > 0
            }
        }
    }()

    /// Run the Android-equivalent ML Kit ensemble. Returns blocks in image-pixel
    /// coordinates (top-left origin) — the same shape the Vision path yields, so
    /// `MangaTranslator` consumes it unchanged.
    func runMLKitOcr(cgImage: CGImage, imageSize: CGSize, sourceLang: String) async -> TextResult {
        guard Self.mlkitAvailable else { return TextResult(blocks: [], language: "") }
        let uiImage = UIImage(cgImage: cgImage)

        // A language explicitly selected by the reader should not be overridden
        // by a different recognizer's longer (but incorrect) OCR output.
        let recognizer: TextRecognizer?
        switch sourceLang.lowercased() {
        case "japanese", "ja": recognizer = MLKitRecognizers.shared.japanese
        case "chinese", "zh": recognizer = MLKitRecognizers.shared.chinese
        case "korean", "ko": recognizer = MLKitRecognizers.shared.korean
        case "english", "en", "spanish", "french", "german", "portuguese", "italian",
             "turkish", "vietnamese", "polish", "dutch", "indonesian":
            recognizer = MLKitRecognizers.shared.latin
        case "auto", "": recognizer = nil
        default:
            // Let Vision handle scripts that these four models do not support.
            return TextResult(blocks: [], language: "")
        }
        if let recognizer {
            let blocks = await Self.recognise(uiImage, recognizer: recognizer)
            return TextResult(blocks: blocks, language: Self.detectScript(blocks.map(\.text).joined()))
        }

        // Four recognizers, run in parallel, best-of by CJK-weighted score —
        // exactly nyora-android's strategy.
        async let ja = Self.recognise(uiImage, recognizer: MLKitRecognizers.shared.japanese)
        async let zh = Self.recognise(uiImage, recognizer: MLKitRecognizers.shared.chinese)
        async let ko = Self.recognise(uiImage, recognizer: MLKitRecognizers.shared.korean)
        async let en = Self.recognise(uiImage, recognizer: MLKitRecognizers.shared.latin)

        let passes = await [ja, zh, ko, en]
        let best = passes.max { Self.score($0.map(\.text).joined()) < Self.score($1.map(\.text).joined()) } ?? []
        return TextResult(blocks: best, language: Self.detectScript(best.map(\.text).joined()))
    }

    /// Bridge one ML Kit `TextRecognizer.process` call to async, mapping its
    /// text blocks into `MangaBlock`s (image-pixel rects, top-left origin).
    private static func recognise(_ image: UIImage, recognizer: TextRecognizer) async -> [MangaBlock] {
        let visionImage = VisionImage(image: image)
        visionImage.orientation = .up
        return await withCheckedContinuation { cont in
            recognizer.process(visionImage) { result, _ in
                guard let result else { cont.resume(returning: []); return }
                // Preserve line geometry rather than accepting an OCR paragraph
                // as one giant speech bubble. The reader joins nearby lines/columns
                // using the page's script and reading direction.
                let blocks: [MangaBlock] = result.blocks.flatMap { block -> [MangaBlock] in
                    let lines = block.lines.compactMap { line -> MangaBlock? in
                        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty, line.frame.width > 0, line.frame.height > 0 else { return nil }
                        return MangaBlock(text: text, boundingBox: line.frame)
                    }
                    if !lines.isEmpty { return lines }
                    let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? [] : [MangaBlock(text: text, boundingBox: block.frame)]
                }
                cont.resume(returning: blocks)
            }
        }
    }
}

/// Lazily-built, shared ML Kit recognizers (model init is expensive; the
/// recognizers are thread-safe for `process`).
private final class MLKitRecognizers {
    static let shared = MLKitRecognizers()
    let japanese = TextRecognizer.textRecognizer(options: JapaneseTextRecognizerOptions())
    let chinese = TextRecognizer.textRecognizer(options: ChineseTextRecognizerOptions())
    let korean = TextRecognizer.textRecognizer(options: KoreanTextRecognizerOptions())
    let latin = TextRecognizer.textRecognizer(options: TextRecognizerOptions())
    private init() {}
}

#else

extension OcrProvider {
    /// ML Kit isn't linked (simulator / package absent) — the Vision ensemble
    /// in `runOcr` is used instead.
    static let mlkitAvailable = false

    func runMLKitOcr(cgImage: CGImage, imageSize: CGSize, sourceLang: String) async -> TextResult {
        TextResult(blocks: [], language: "en")
    }
}

#endif
