import SwiftUI
import UIKit
import CoreText

/// Draws translated bubbles over a manga page: pass 1 paints an opaque fill to erase the
/// original text, pass 2 draws the translated line. Maps image-pixel boxes into the
/// aspect-fit display rect. Ported from the macApp's `TranslationOverlayView` (AppKit→UIKit).
struct TranslationOverlayView: View {
    let blocks: [TranslatedBlock]
    let imageSize: CGSize
    let containerSize: CGSize

    private let coverExpand: CGFloat = 6
    private let textPad: CGFloat = 5
    private let minFont: CGFloat = 6
    private let maxFont: CGFloat = 38

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(blocks) { block in
                if block.state != .translating,
                   !block.translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   block.translatedText != block.originalText {
                    let vr = coverRect(for: block.boundingBox)
                    let padding = min(textPad, min(vr.width, vr.height) * 0.12)
                    let textRect = vr.insetBy(dx: padding, dy: padding)
                    let rtl = PersianTranslation.isRTL(block.translatedText)
                    let fontSize = fitFontSize(text: block.translatedText, box: textRect, rtl: rtl)
                    // If the region is too small to show the whole translation, leave the
                    // original visible rather than painting an illegible, truncated overlay.
                    if let fontSize, vr.width > 0, vr.height > 0 {
                        let isDark = block.backgroundColor.luminance < 0.45
                        ZStack {
                            block.backgroundColor
                            BubbleLabel(text: block.translatedText, fontSize: fontSize,
                                        rtl: rtl, color: isDark ? .white : .black)
                                .frame(width: textRect.width, height: textRect.height)
                        }
                        .frame(width: vr.width, height: vr.height)
                        .clipped()
                        .position(x: vr.midX, y: vr.midY)
                    }
                }
            }
        }
        .frame(width: containerSize.width, height: containerSize.height)
        .allowsHitTesting(false)
    }

    private var aspectFitTransform: (scale: CGFloat, dx: CGFloat, dy: CGFloat) {
        guard imageSize.width > 0, imageSize.height > 0 else { return (1, 0, 0) }
        let s = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        return (s,
                (containerSize.width - imageSize.width * s) / 2,
                (containerSize.height - imageSize.height * s) / 2)
    }

    private func viewRect(for imgBox: CGRect) -> CGRect {
        let (s, dx, dy) = aspectFitTransform
        return CGRect(x: imgBox.minX * s + dx, y: imgBox.minY * s + dy,
                      width: imgBox.width * s, height: imgBox.height * s)
    }

    private func coverRect(for imgBox: CGRect) -> CGRect {
        viewRect(for: imgBox).insetBy(dx: -coverExpand, dy: -coverExpand)
    }

    private func fitFontSize(text: String, box: CGRect, rtl: Bool) -> CGFloat? {
        guard box.width > 0, box.height > 0 else { return nil }
        func fits(_ size: CGFloat) -> Bool {
            let text = BubbleLabel.attributed(text, fontSize: size, rtl: rtl, color: .black)
            let measured = text.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            return ceil(measured.height) <= box.height && ceil(measured.width) <= box.width
        }
        // Binary search uses the actual rendering font and writing direction.
        let smallest = minFont
        guard fits(smallest) else { return nil }
        var lo = smallest, hi = min(maxFont, box.height)
        for _ in 0..<9 {
            let mid = (lo + hi) / 2
            if fits(mid) { lo = mid } else { hi = mid }
        }
        return lo
    }
}

/// UIKit lays out bidirectional text, Persian shaping, punctuation and mixed Latin names.
private struct BubbleLabel: UIViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let rtl: Bool
    let color: UIColor

    private static let registeredFont: Bool = {
        guard let url = Bundle.main.url(forResource: "Vazirmatn-Regular", withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    static func attributed(_ text: String, fontSize: CGFloat, rtl: Bool, color: UIColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        paragraph.lineBreakMode = .byWordWrapping
        if rtl { _ = registeredFont }
        let font = rtl ? UIFont(name: "Vazirmatn-Regular", size: fontSize) : nil
        return NSAttributedString(string: text, attributes: [
            .font: font ?? UIFont.systemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: color, .paragraphStyle: paragraph
        ])
    }

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.textAlignment = .center
        label.lineBreakMode = .byWordWrapping
        label.isUserInteractionEnabled = false
        label.adjustsFontSizeToFitWidth = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        label.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
        label.attributedText = Self.attributed(text, fontSize: fontSize, rtl: rtl, color: color)
    }
}

extension Color {
    var luminance: Double {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return Double(r) * 0.299 + Double(g) * 0.587 + Double(b) * 0.114
    }
}
