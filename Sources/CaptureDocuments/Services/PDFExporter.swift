import Foundation
import CoreGraphics
import ImageIO

enum PDFExportError: LocalizedError {
    case cannotCreate
    case noPages
    case unreadablePage(Int, URL)
    case recognitionFailed(Int, Error)
    case incompletePDF

    var errorDescription: String? {
        switch self {
        case .cannotCreate: return "PDFファイルを作成できませんでした。保存先を確認してください。"
        case .noPages: return "書き出すページがありません。"
        case .unreadablePage(let number, let url):
            return "書き出し対象の\(number)ページ目（\(url.lastPathComponent)）を読み込めませんでした。"
        case .recognitionFailed(let number, let error):
            return "書き出し対象の\(number)ページ目の文字認識に失敗しました。再試行するか、文字認識をオフにしてください。\n\(error.localizedDescription)"
        case .incompletePDF:
            return "すべてのページをPDFに保存できませんでした。保存先の空き容量を確認してください。"
        }
    }
}

/// 撮影した画像を 1 ページずつ並べて PDF にする
enum PDFExporter {
    enum Destination {
        case file(URL)
        case datedFile(in: URL, at: Date = Date())

        var directory: URL {
            switch self {
            case .file(let url): return url.deletingLastPathComponent()
            case .datedFile(let directory, _): return directory
            }
        }
    }

    static func suggestedFilename(at date: Date = Date(), sequence: Int = 1) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = sequence == 1 ? "" : "-\(sequence)"
        return "capture-\(formatter.string(from: date))\(suffix).pdf"
    }

    /// - Parameters:
    ///   - scale: Retina 倍率。画面上の大きさ（ポイント）をそのままページの大きさにする
    ///   - ocr: true なら文字認識をかけ、見えないテキストを重ねる（検索・コピーできる PDF になる）
    ///   - progress: 1 ページ終わるごとに（終わったページ数, 全ページ数）で呼ばれる
    @discardableResult
    static func export(
        pages: [URL],
        scale: CGFloat,
        to destination: Destination,
        ocr: Bool = false,
        progress: (@Sendable (Int, Int) async -> Void)? = nil
    ) async throws -> URL {
        guard !pages.isEmpty else { throw PDFExportError.noPages }
        let files = FileManager.default
        let replacing: Bool
        if case .file(let url) = destination {
            replacing = files.fileExists(atPath: url.path)
        } else {
            replacing = false
        }
        let temporary = destination.directory.appendingPathComponent(".capture-\(UUID().uuidString).pdf")
        defer { try? files.removeItem(at: temporary) }

        try await write(pages: pages, scale: scale, to: temporary, ocr: ocr, progress: progress)
        guard CGPDFDocument(temporary as CFURL)?.numberOfPages == pages.count else {
            throw PDFExportError.incompletePDF
        }
        switch destination {
        case .file(let url):
            if replacing {
                _ = try files.replaceItemAt(url, withItemAt: temporary)
            } else {
                try files.moveItem(at: temporary, to: url)
            }
            return url
        case .datedFile(let directory, let date):
            return try moveToAvailableFilename(temporary, in: directory, at: date)
        }
    }

    private static func moveToAvailableFilename(_ temporary: URL, in directory: URL, at date: Date) throws -> URL {
        var sequence = 1
        while true {
            let url = directory.appendingPathComponent(suggestedFilename(at: date, sequence: sequence))
            do {
                try FileManager.default.moveItem(at: temporary, to: url)
                return url
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                sequence += 1
            }
        }
    }

    private static func write(
        pages: [URL], scale: CGFloat, to url: URL, ocr: Bool, progress: (@Sendable (Int, Int) async -> Void)?
    ) async throws {
        let info: [CFString: Any] = [kCGPDFContextCreator: "CaptureDocuments"]
        guard let ctx = CGContext(url as CFURL, mediaBox: nil, info as CFDictionary) else {
            throw PDFExportError.cannotCreate
        }
        defer { ctx.closePDF() }

        for (index, pageURL) in pages.enumerated() {
            guard let img = loadImage(pageURL) else {
                throw PDFExportError.unreadablePage(index + 1, pageURL)
            }
            let lines: [OCR.Line]
            do {
                lines = ocr ? try await OCR.recognize(img) : []
            } catch {
                throw PDFExportError.recognitionFailed(index + 1, error)
            }
            autoreleasepool {
                let s = max(scale, 1)
                var box = CGRect(x: 0, y: 0, width: CGFloat(img.width) / s, height: CGFloat(img.height) / s)
                ctx.beginPage(mediaBox: &box)
                ctx.draw(img, in: box)
                if !lines.isEmpty {
                    InvisibleTextLayer.draw(lines, in: ctx, pageRect: box)
                }
                ctx.endPage()
            }
            await progress?(index + 1, pages.count)
        }
    }

    private static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let provider = CGDataProvider(url: url as CFURL) else { return nil }
        if url.pathExtension.lowercased() == "jpg" {
            // JPEG はデータをそのまま PDF に埋め込む（再圧縮しない）
            return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        return CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
