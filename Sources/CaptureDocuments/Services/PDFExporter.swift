import Foundation
import CoreGraphics

enum PDFExportError: LocalizedError {
    case cannotCreate
    case noPages

    var errorDescription: String? {
        switch self {
        case .cannotCreate: return "PDFファイルを作成できませんでした。保存先を確認してください。"
        case .noPages: return "書き出すページがありません。"
        }
    }
}

/// 撮影した画像を 1 ページずつ並べて PDF にする
enum PDFExporter {
    /// - Parameters:
    ///   - scale: Retina 倍率。画面上の大きさ（ポイント）をそのままページの大きさにする
    ///   - ocr: true なら文字認識をかけ、見えないテキストを重ねる（検索・コピーできる PDF になる）
    ///   - progress: 1 ページ終わるごとに（終わったページ数, 全ページ数）で呼ばれる
    static func export(
        pages: [URL],
        scale: CGFloat,
        to url: URL,
        ocr: Bool = false,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws {
        guard !pages.isEmpty else { throw PDFExportError.noPages }
        let info: [CFString: Any] = [kCGPDFContextCreator: "CaptureDocuments"]
        guard let ctx = CGContext(url as CFURL, mediaBox: nil, info as CFDictionary) else {
            throw PDFExportError.cannotCreate
        }

        for (index, pageURL) in pages.enumerated() {
            defer { progress?(index + 1, pages.count) }
            autoreleasepool {
                guard let provider = CGDataProvider(url: pageURL as CFURL) else { return }
                let image: CGImage?
                if pageURL.pathExtension.lowercased() == "jpg" {
                    // JPEG はデータをそのまま PDF に埋め込む（再圧縮しない）
                    image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                } else {
                    image = CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                }
                guard let img = image else { return }
                let s = max(scale, 1)
                var box = CGRect(x: 0, y: 0, width: CGFloat(img.width) / s, height: CGFloat(img.height) / s)
                ctx.beginPage(mediaBox: &box)
                ctx.draw(img, in: box)
                if ocr, let lines = try? OCR.recognize(img), !lines.isEmpty {
                    InvisibleTextLayer.draw(lines, in: ctx, pageRect: box)
                }
                ctx.endPage()
            }
        }
        ctx.closePDF()
    }
}
