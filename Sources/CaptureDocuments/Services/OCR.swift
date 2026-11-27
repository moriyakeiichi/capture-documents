import Foundation
import CoreGraphics
import CoreText
import Vision

/// macOS 標準の文字認識（Vision）でページ画像から文字を読み取る
enum OCR {
    struct Line {
        var text: String
        /// 画像に対する割合（0〜1）。原点は左下（PDF と同じ向き）
        var box: CGRect
    }

    /// 読み取れなかったときは空の配列を返す
    static func recognize(_ image: CGImage) async -> [Line] {
        if #available(macOS 15.0, *) {
            // macOS 15 以降の新しい文字認識。日本語の縦書きも読める
            return (try? await recognizeModern(image)) ?? []
        }
        // macOS 14：従来の文字認識（縦書きはほとんど読めない）
        return (try? recognizeLegacy(image)) ?? []
    }

    @available(macOS 15.0, *)
    private static func recognizeModern(_ image: CGImage) async throws -> [Line] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = [Locale.Language(identifier: "ja-JP"), Locale.Language(identifier: "en-US")]
        let observations = try await request.perform(on: image)
        return observations.compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Line(text: text, box: observation.boundingBox.cgRect)
        }
    }

    private static func recognizeLegacy(_ image: CGImage) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ja-JP", "en-US"]

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        return (request.results ?? []).compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Line(text: text, box: observation.boundingBox)
        }
    }
}

/// 読み取った文字を、見えないテキストとしてページに重ねる（検索・コピー用）
enum InvisibleTextLayer {
    private static let fontName = "HiraginoSans-W3" as CFString

    static func draw(_ lines: [OCR.Line], in ctx: CGContext, pageRect: CGRect) {
        ctx.saveGState()
        ctx.setTextDrawingMode(.invisible)
        for line in lines {
            let box = CGRect(
                x: pageRect.minX + line.box.minX * pageRect.width,
                y: pageRect.minY + line.box.minY * pageRect.height,
                width: line.box.width * pageRect.width,
                height: line.box.height * pageRect.height
            )
            guard box.width > 1, box.height > 1 else { continue }

            let count = line.text.count
            if count > 1, box.height > box.width * 1.5 {
                drawVertical(line.text, in: box, ctx: ctx)
            } else {
                drawHorizontal(line.text, in: box, ctx: ctx)
            }
        }
        ctx.restoreGState()
    }

    /// 横書き：枠の高さに合わせた大きさで書き、幅は横方向の伸縮で合わせる
    private static func drawHorizontal(_ text: String, in box: CGRect, ctx: CGContext) {
        let fontSize = box.height * 0.85
        let line = makeLine(text, size: fontSize)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard width > 0 else { return }

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: box.minX, y: box.minY + box.height * 0.15)
        ctx.scaleBy(x: box.width / width, y: 1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// 縦書き：1 行を 90° 回して上から下へ書く。
    /// 1 文字ずつ置くと検索やコピーで文字がばらばらになるため、行ごとにまとめる
    private static func drawVertical(_ text: String, in box: CGRect, ctx: CGContext) {
        let fontSize = box.width * 0.85
        let line = makeLine(text, size: fontSize)
        let length = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard length > 0 else { return }

        ctx.saveGState()
        ctx.textMatrix = .identity
        // 枠の上端から下へ向かって書く（文字の下側が枠の左に来る）
        ctx.translateBy(x: box.minX + box.width * 0.15, y: box.maxY)
        ctx.rotate(by: -.pi / 2)
        ctx.scaleBy(x: box.height / length, y: 1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func makeLine(_ text: String, size: CGFloat) -> CTLine {
        let font = CTFontCreateWithName(fontName, max(size, 1), nil)
        let attrs = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let str = NSAttributedString(string: text, attributes: attrs)
        return CTLineCreateWithAttributedString(str)
    }
}
