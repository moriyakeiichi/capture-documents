import CoreGraphics
import CoreText
import PDFKit
import XCTest
@testable import CaptureDocuments

final class PDFExporterTests: XCTestCase {
    func testWritesPagesInOrderWithTheirPointSizes() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let portrait = try makePage(in: directory, width: 200, height: 340, format: .png)
        let landscape = try makePage(in: directory, width: 320, height: 200, format: .jpeg)
        let output = directory.appendingPathComponent("capture.pdf")

        try await PDFExporter.export(pages: [portrait, landscape], scale: 2, to: output)

        let pdf = try XCTUnwrap(CGPDFDocument(output as CFURL))
        XCTAssertEqual(pdf.numberOfPages, 2)
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox).size, CGSize(width: 100, height: 170))
        XCTAssertEqual(pdf.page(at: 2)?.getBoxRect(.mediaBox).size, CGSize(width: 160, height: 100))
    }

    func testInvalidImageKeepsExistingPDFAndRemovesPartialExport() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = try makePage(in: directory, width: 100, height: 100, format: .png)
        let output = directory.appendingPathComponent("capture.pdf")
        try await PDFExporter.export(pages: [page], scale: 1, to: output)
        let original = try Data(contentsOf: output)
        let corrupt = directory.appendingPathComponent("corrupt.png")
        try Data("invalid image".utf8).write(to: corrupt)

        do {
            try await PDFExporter.export(pages: [page, corrupt], scale: 1, to: output)
            XCTFail("A partially exported PDF must not replace the original.")
        } catch PDFExportError.unreadablePage(let number, let url) {
            XCTAssertEqual(number, 2)
            XCTAssertEqual(url, corrupt)
        }

        XCTAssertEqual(try Data(contentsOf: output), original)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), [
            page.lastPathComponent, corrupt.lastPathComponent, output.lastPathComponent,
        ])

        try await PDFExporter.export(pages: [page, page], scale: 1, to: output)
        let replaced = try XCTUnwrap(CGPDFDocument(output as CFURL))
        XCTAssertEqual(replaced.numberOfPages, 2)
    }

    func testOCRAddsSearchableText() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = try makePage(in: directory, width: 880, height: 230, format: .png, text: "Capture Documents")
        let output = directory.appendingPathComponent("searchable.pdf")

        try await PDFExporter.export(pages: [page], scale: 1, to: output, ocr: true)

        let document = try XCTUnwrap(PDFDocument(url: output))
        let text = try XCTUnwrap(document.page(at: 0)?.string)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("Capture Documents"), text)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePage(in directory: URL, width: Int, height: Int, format: ImageFormat, text: String? = nil) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        if let text {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 62, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
            ))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: 40, y: 95)
            CTLineDraw(line, context)
        }

        let image = try XCTUnwrap(context.makeImage())
        let url = directory.appendingPathComponent("\(width)x\(height).\(format.fileExtension)")
        try ImageWriter.write(image, to: url, format: format)
        return url
    }
}
