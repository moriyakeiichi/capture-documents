import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ImageFormat: String, CaseIterable, Identifiable {
    case jpeg
    case png

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jpeg: return "標準（JPEG・ファイルが軽い）"
        case .png: return "高画質（PNG・ファイルが重い）"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        }
    }

    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        }
    }
}

enum ImageWriterError: LocalizedError {
    case failed(URL)

    var errorDescription: String? {
        switch self {
        case .failed(let url): return "画像を保存できませんでした: \(url.lastPathComponent)"
        }
    }
}

enum ImageWriter {
    static func write(_ image: CGImage, to url: URL, format: ImageFormat) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw ImageWriterError.failed(url)
        }
        var props: [CFString: Any] = [:]
        if format == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ImageWriterError.failed(url)
        }
    }
}

/// 「前のページと同じか」を判定するための縮小グレースケール画像
enum ImageCompare {
    static let side = 256

    static func thumbnail(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side)
        let ok = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return ok ? pixels : nil
    }

    /// 変化したピクセルが全体の 0.15% 未満なら「同じページ」とみなす
    static func isSame(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return false }
        var changed = 0
        for i in 0..<a.count where abs(Int(a[i]) - Int(b[i])) > 24 {
            changed += 1
        }
        return Double(changed) / Double(a.count) < 0.0015
    }

    /// ほぼ真っ黒（撮影が禁止されている、または許可がない）
    static func isBlack(_ a: [UInt8]) -> Bool {
        guard let mx = a.max() else { return true }
        return mx < 16
    }
}
