import Foundation
import CoreGraphics
import SwiftUI
import CryptoKit
import UIKit

/// Orchestrates the manga-translation pipeline, mirroring nyora-android's `MangaTranslator`:
/// OCR → merge blocks into bubbles → machine translation (Google) → Apple Intelligence
/// refine. Emits an `AsyncStream` of the page's blocks at each stage so the overlay updates
/// progressively (TRANSLATING → MT → REFINED).
actor MangaTranslator {
    private let ocr = OcrProvider()
    private let googleTranslate = GoogleTranslate()
    private let byok = ByokTranslator()

    // Per-page result cache (bounded LRU) so panning/zoom/scroll/layout doesn't re-run the whole
    // OCR + MT pipeline for a page already translated (the reader re-invokes on every layout pass).
    private var cache: [String: [TranslatedBlock]] = [:]
    private var cacheOrder: [String] = []
    private static let cacheLimit = 60

    private var cacheGeneration = 0
    private let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Nyora-Persian-Translations-v1", isDirectory: true)
    private let contextDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Nyora-Persian-Context-v1", isDirectory: true)

    private struct StoredBlock: Codable {
        let id: String
        let original: String
        let translated: String
        let box: CGRect
        let state: Int
        let rgba: [Double]

        init(_ block: TranslatedBlock) {
            id = block.id; original = block.originalText; translated = block.translatedText
            box = block.boundingBox; state = block.state.rawValue
            var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
            UIColor(block.backgroundColor).getRed(&r, green: &g, blue: &b, alpha: &a)
            rgba = [Double(r), Double(g), Double(b), Double(a)]
        }

        var block: TranslatedBlock? {
            guard rgba.count == 4, let state = TranslationState(rawValue: state) else { return nil }
            return TranslatedBlock(id: id, originalText: original, translatedText: translated,
                                   boundingBox: box, state: state,
                                   backgroundColor: Color(red: rgba[0], green: rgba[1], blue: rgba[2], opacity: rgba[3]))
        }
    }

    private struct SeriesContext: Codable {
        var names: [String: String] = [:]
        var recent: [String] = []
    }

    private var seriesContexts: [String: SeriesContext] = [:]

    private nonisolated static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func url(_ key: String, in directory: URL) -> URL {
        directory.appendingPathComponent(Self.digest(key) + ".json")
    }

    private func save<T: Encodable>(_ value: T, to file: URL) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
            var directoryURL = file.deletingLastPathComponent()
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            try? directoryURL.setResourceValues(resourceValues)
        } catch { /* Translation remains usable when disk storage is unavailable. */ }
    }

    private func cachedBlocks(_ key: String, persistent: Bool) -> [TranslatedBlock]? {
        if let hit = cache[key] {
            cacheOrder.removeAll { $0 == key }
            cacheOrder.append(key)
            return hit
        }
        guard persistent, let data = try? Data(contentsOf: url(key, in: directory)),
              let stored = try? JSONDecoder().decode([StoredBlock].self, from: data) else { return nil }
        let hit = stored.compactMap(\.block)
        guard hit.count == stored.count else { return nil }
        storeMemory(key, hit)
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url(key, in: directory).path)
        return hit
    }

    private func storeMemory(_ key: String, _ blocks: [TranslatedBlock]) {
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        if cacheOrder.count > Self.cacheLimit { cache.removeValue(forKey: cacheOrder.removeFirst()) }
        cache[key] = blocks
    }

    private func storeBlocks(_ key: String, _ blocks: [TranslatedBlock], persistent: Bool, generation: Int) {
        guard generation == cacheGeneration else { return }
        storeMemory(key, blocks)
        if persistent {
            save(blocks.map(StoredBlock.init), to: url(key, in: directory))
            prune(directory, maxBytes: 128 * 1024 * 1024)
        }
    }

    private func prune(_ folder: URL, maxBytes: Int) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        let entries = files.compactMap { file -> (URL, Int, Date)? in
            guard let values = try? file.resourceValues(forKeys: keys) else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var total = entries.reduce(0) { $0 + $1.1 }
        for (file, size, _) in entries where total > maxBytes {
            if (try? FileManager.default.removeItem(at: file)) != nil { total -= size }
        }
    }

    private func context(for key: String, persistent: Bool) -> SeriesContext {
        guard !key.isEmpty else { return SeriesContext() }
        if let context = seriesContexts[key] { return context }
        if persistent, let data = try? Data(contentsOf: url(key, in: contextDirectory)),
           let context = try? JSONDecoder().decode(SeriesContext.self, from: data) {
            seriesContexts[key] = context
            return context
        }
        return SeriesContext()
    }

    private func remember(key: String, names: [String: String], originals: [String], translations: [String],
                          persistent: Bool, generation: Int) {
        guard !key.isEmpty, generation == cacheGeneration else { return }
        var value = context(for: key, persistent: persistent)
        for (name, spelling) in names where value.names.count < 200 {
            guard name.count >= 2, name.count <= 80, spelling.count <= 80, PersianTranslation.isRTL(spelling),
                  originals.contains(where: { $0.localizedCaseInsensitiveContains(name) }) else { continue }
            if value.names[name] == nil { value.names[name] = PersianTranslation.normalize(spelling) }
        }
        value.recent = Array(translations.suffix(8)).map { String($0.prefix(250)) }
        if seriesContexts.count >= 30, seriesContexts[key] == nil, let first = seriesContexts.keys.first {
            seriesContexts.removeValue(forKey: first)
        }
        seriesContexts[key] = value
        if persistent {
            save(value, to: url(key, in: contextDirectory))
            prune(contextDirectory, maxBytes: 8 * 1024 * 1024)
        }
    }

    func clearCache() {
        cacheGeneration += 1
        cache.removeAll(); cacheOrder.removeAll(); seriesContexts.removeAll()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.removeItem(at: contextDirectory)
    }

    /// Optional bring-your-own-key config, passed through when the engine is `.byok`.
    struct ByokConfig {
        let endpoint: String
        let apiKey: String
        let model: String
    }

    /// Stream the translation of one page.
    /// - engine: which backend translates the merged OCR bubbles.
    /// - useAppleIntelligence: run the on-device refine/polish layer afterwards
    ///   when available (independent of the primary engine).
    /// - byokConfig: required when `engine == .byok`.
    nonisolated func translatePageStream(
        cgImage: CGImage,
        imageSize: CGSize,
        sourceLang: String,
        targetLang: String,
        engine: TranslationEngine = .google,
        useAppleIntelligence: Bool,
        byokConfig: ByokConfig? = nil,
        pageKey: String = "",
        seriesKey: String = "",
        persistentCache: Bool = true,
        colloquialPersian: Bool = true,
        glossary: String = ""
    ) -> AsyncStream<[TranslatedBlock]> {
        AsyncStream { continuation in
            let work = Task {
                guard !Task.isCancelled else { continuation.finish(); return }
                let targetCode = TranslationConfig.googleLangCode(for: targetLang)
                // Do not include the API key itself, but do include all settings
                // that can change a result.  This prevents an old BYOK provider
                // or model result from being painted after the configuration changes.
                let byokIdentity = byokConfig.map {
                    "\(AIEndpointPolicy.cacheIdentity(for: $0.endpoint))|\($0.model.trimmingCharacters(in: .whitespacesAndNewlines))"
                } ?? ""
                let generation = await self.cacheGeneration
                // The bitmap hash prevents collisions between sources, split halves, or changed images.
                let bitmapHash: String
                if let pixels = cgImage.dataProvider?.data {
                    bitmapHash = SHA256.hash(data: pixels as Data).map { String(format: "%02x", $0) }.joined()
                } else {
                    bitmapHash = "\(cgImage.width)x\(cgImage.height)"
                }
                let cacheKey = "\(pageKey)|\(cgImage.width)x\(cgImage.height)|\(bitmapHash)|\(sourceLang)|\(targetCode)|\(engine)|\(useAppleIntelligence)|\(byokIdentity)|\(colloquialPersian)|\(Self.digest(glossary))"
                let contextKey = "\(seriesKey)|\(targetCode)|\(byokIdentity)"

                // Cached hit (same page + settings already translated) → paint instantly, no rework.
                if !pageKey.isEmpty, let hit = await self.cachedBlocks(cacheKey, persistent: persistentCache), !hit.isEmpty {
                    guard !Task.isCancelled else { continuation.finish(); return }
                    continuation.yield(hit)
                    continuation.finish()
                    return
                }

                // 1) OCR → bubbles
                let result = await ocr.runOcr(cgImage: cgImage, imageSize: imageSize, sourceLang: sourceLang)
                guard !Task.isCancelled else { continuation.finish(); return }
                if result.isEmpty { continuation.finish(); return }
                let bubbles = mergeBlocksIntoBubbles(result.blocks, language: TranslationConfig.mtSourceCode(for: sourceLang, detected: result.language))
                // The script OCR actually read wins over an "AUTO" setting. The MT
                // layer needs a PINNED source language: `sl=auto` lets Google
                // re-detect per request (so a bisected page can translate its two
                // halves as different languages), and the honorific and sound-effect
                // rules are keyed off it — they must not run on Chinese, where 殿 and
                // 君 are ordinary words.
                let mtSource = TranslationConfig.mtSourceCode(for: sourceLang, detected: result.language)

                // 2) Initial blocks (TRANSLATING) with sampled bubble background colour
                var blocks: [TranslatedBlock] = bubbles.enumerated().map { idx, b in
                    TranslatedBlock(
                        id: "\(idx)",
                        originalText: b.text,
                        translatedText: b.text,
                        boundingBox: b.box,
                        state: .translating,
                        backgroundColor: sampleBgColor(cgImage: cgImage, box: b.box)
                    )
                }
                continuation.yield(blocks)

                // 3) Primary translation — select the engine.
                let originals = blocks.map(\.originalText)
                let aiReady = await AppleIntelligenceRefiner.shared.isReady
                var effectiveEngine = engine
                // Fall back to Google if Apple Intelligence was requested but
                // isn't available (Simulator, iOS < 26, not enabled).
                if effectiveEngine == .appleIntelligence, !aiReady || targetCode == "fa" {
                    effectiveEngine = .google
                }

                let mt: [String]
                var cacheable = true
                switch effectiveEngine {
                case .google:
                    if targetCode == "fa" {
                        let translated = await googleTranslate.translatePersian(originals, from: mtSource)
                        mt = translated.lines
                        cacheable = translated.complete
                    } else {
                        mt = await googleTranslate.translateBatch(originals, to: targetCode, from: mtSource)
                    }
                case .appleIntelligence:
                    mt = await AppleIntelligenceRefiner.shared.translate(
                        originals, sourceLang: sourceLang, targetLanguage: targetLang)
                case .byok:
                    if let cfg = byokConfig, !cfg.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       AIEndpointPolicy.chatCompletionsURL(baseURL: cfg.endpoint) != nil {
                        let previous = await self.context(for: contextKey, persistent: persistentCache)
                        let names = previous.names.merging(PersianTranslation.glossary(glossary)) { _, manual in manual }
                        // Direct AI requests don't send OCR text to Google. On a failed
                        // request, keep the original visible so the user can switch engines.
                        let translated = await byok.translate(
                            originals: originals,
                            mtDrafts: originals,
                            sourceLang: mtSource,
                            targetLang: targetLang,
                            config: .init(endpoint: cfg.endpoint, apiKey: cfg.apiKey, model: cfg.model),
                            glossary: names, previousDialogue: previous.recent, colloquial: colloquialPersian)
                        mt = translated.lines
                        cacheable = translated.complete
                        if translated.complete, targetCode == "fa", !Task.isCancelled, !seriesKey.isEmpty {
                            await self.remember(key: contextKey, names: translated.names, originals: originals,
                                                translations: mt, persistent: persistentCache, generation: generation)
                        }
                    } else {
                        mt = originals
                        cacheable = false
                    }
                }
                guard !Task.isCancelled else { continuation.finish(); return }
                for i in blocks.indices where i < mt.count {
                    blocks[i].translatedText = targetCode == "fa" ? PersianTranslation.normalize(mt[i]) : mt[i]
                    blocks[i].state = .mt
                }
                continuation.yield(blocks)

                // 4) Apple Intelligence refine (on-device polish). Skipped when
                // Apple Intelligence was already the primary engine (no point
                // polishing its own output twice).
                if useAppleIntelligence, effectiveEngine != .appleIntelligence, aiReady, targetCode != "fa" {
                    let polished = await AppleIntelligenceRefiner.shared.refine(
                        originals: originals, drafts: blocks.map(\.translatedText), targetLanguage: targetLang)
                    guard !Task.isCancelled else { continuation.finish(); return }
                    for i in blocks.indices where i < polished.count {
                        if !polished[i].isEmpty { blocks[i].translatedText = polished[i] }
                        blocks[i].state = .refined
                    }
                    continuation.yield(blocks)
                }
                guard !Task.isCancelled else { continuation.finish(); return }
                if !pageKey.isEmpty, cacheable, blocks.allSatisfy({
                    !$0.translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }), (targetCode == "fa" || blocks.allSatisfy({ $0.translatedText != $0.originalText })) {
                    await self.storeBlocks(cacheKey, blocks, persistent: persistentCache, generation: generation)
                }
                continuation.finish()
            }
            // A page cell is often recycled before OCR/network work completes.
            // Tie that work to the stream lifetime so it cannot continue
            // consuming CPU or sending requests after the reader moved on.
            continuation.onTermination = { @Sendable _ in work.cancel() }
        }
    }

    // MARK: Bubble clustering (Enhanced with 8-direction ray casting)

    struct MangaBubble { let text: String; let box: CGRect }

    nonisolated func mergeBlocksIntoBubbles(_ blocks: [OcrProvider.MangaBlock], language: String) -> [MangaBubble] {
        if blocks.isEmpty { return [] }
        let n = blocks.count
        var adj = Array(repeating: Set<Int>(), count: n)
        let cjk = ["ja", "zh", "zh-CN", "ko"].contains(language)
        let avgW = blocks.map { $0.boundingBox.width }.reduce(0, +) / CGFloat(n)
        let avgH = blocks.map { $0.boundingBox.height }.reduce(0, +) / CGFloat(n)
        // Use local line sizes rather than the largest bubble on a page.
        // Nearby parallel lines belong together; distant side-by-side balloons do not.
        for i in 0..<n {
            let a = blocks[i].boundingBox
            for j in (i+1)..<n {
                let b = blocks[j].boundingBox
                let minW = max(1, min(a.width, b.width))
                let minH = max(1, min(a.height, b.height))
                let horizontalOverlap = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
                let verticalOverlap = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
                let gapX = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))
                let gapY = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
                let vertical = cjk && a.height > a.width * 1.3 && b.height > b.width * 1.3
                let aligned = vertical
                    ? (verticalOverlap > minH * 0.45 && gapX <= minW * 0.85)
                    : (horizontalOverlap > minW * 0.38 && gapY <= minH * 0.75)
                let sameLine = !vertical && verticalOverlap > minH * 0.7 && gapX < minH * 0.45
                let sameColumn = vertical && horizontalOverlap > minW * 0.7 && gapY < minW * 0.6
                if a.intersects(b) || aligned || sameLine || sameColumn {
                    adj[i].insert(j); adj[j].insert(i)
                }
            }
        }

        // 2) Connected Components (Graph BFS)
        var components: [[Int]] = []
        var visited = Set<Int>()
        for i in 0..<n {
            if visited.contains(i) { continue }
            var component: [Int] = []
            var stack = [i]
            visited.insert(i)
            while !stack.isEmpty {
                let curr = stack.removeLast()
                component.append(curr)
                for neighbor in adj[curr] {
                    if !visited.contains(neighbor) {
                        visited.insert(neighbor)
                        stack.append(neighbor)
                    }
                }
            }
            components.append(component)
        }
        
        // 3) Reconstruct Bubbles
        let bubbles = components.map { indices in
            let cluster = indices.map { blocks[$0] }
            
            // Sort reading order based on dominant direction
            let box = cluster.reduce(cluster[0].boundingBox) { $0.union($1.boundingBox) }
            let isVertical = cjk && cluster.filter { $0.boundingBox.height > $0.boundingBox.width * 1.3 }.count * 2 > cluster.count
            
            let sorted: [OcrProvider.MangaBlock]
            if isVertical {
                // Vertical Japanese: Right-to-left columns, Top-to-bottom rows
                sorted = cluster.sorted {
                    let band = max(1, avgW * 0.5)
                    let first = Int($0.boundingBox.midX / band), second = Int($1.boundingBox.midX / band)
                    if first != second { return first > second }
                    return $0.boundingBox.midY < $1.boundingBox.midY // TTB
                }
            } else {
                // Horizontal: Top-to-bottom, Left-to-right
                sorted = cluster.sorted {
                    let band = max(1, avgH * 0.5)
                    let first = Int($0.boundingBox.midY / band), second = Int($1.boundingBox.midY / band)
                    if first != second { return first < second }
                    return $0.boundingBox.midX < $1.boundingBox.midX // LTR
                }
            }
            
            return MangaBubble(text: sorted.map(\.text).joined(separator: isVertical ? "" : " "), box: box)
        }
        // Japanese pages read right-to-left within a row; scroll comics read down.
        // Group by row bands rather than a non-transitive distance comparator.
        let rowHeight = max(1, min(avgH, 80))
        return bubbles.sorted {
            let a = Int($0.box.midY / rowHeight), b = Int($1.box.midY / rowHeight)
            if a != b { return a < b }
            return language == "ja" ? $0.box.midX > $1.box.midX : $0.box.midX < $1.box.midX
        }
    }

    // MARK: Bubble background colour (brightest interior sample)

    private nonisolated func sampleBgColor(cgImage: CGImage, box: CGRect) -> Color {
        let w = cgImage.width, h = cgImage.height
        let xs = [box.minX + box.width * 0.25, box.midX, box.minX + box.width * 0.75]
        let ys = [box.minY + box.height * 0.25, box.midY, box.minY + box.height * 0.75]
        let points = xs.flatMap { x in ys.map { y in (Int(x), Int(y)) } }
            .filter { $0.0 >= 0 && $0.0 < w && $0.1 >= 0 && $0.1 < h }
        guard !points.isEmpty,
              let data = cgImage.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return .white }
        let bpp = cgImage.bitsPerPixel / 8
        let bpr = cgImage.bytesPerRow
        let len = CFDataGetLength(data)
        var best: (Int, Color) = (-1, .white)
        for (x, y) in points {
            let offset = y * bpr + x * bpp
            guard offset + 2 < len else { continue }
            let r = Int(ptr[offset]), g = Int(ptr[offset + 1]), b = Int(ptr[offset + 2])
            let brightness = r + g + b
            if brightness > best.0 {
                best = (brightness, Color(red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255))
            }
        }
        return best.1
    }
}
