import Foundation
import AppKit
import CoreGraphics

/// ページをめくるときに送るキー操作のプリセット
struct PagePreset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    /// macOS の仮想キーコード（例: 123 = ←, 124 = →）
    var keyCode: UInt16
    /// 画面表示用のキー名
    var keyLabel: String
    var modifiers: KeyModifiers = []
    /// キーを押してから撮影するまでの待ち時間（秒）
    var delay: Double = 1.0

    var keyDisplay: String { modifiers.symbols + keyLabel }
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "無題のプリセット" : trimmed
    }

    static let delayRange = 0.2...5.0

    var validDelay: Double {
        guard delay.isFinite else { return 1.0 }
        return min(max(delay, Self.delayRange.lowerBound), Self.delayRange.upperBound)
    }

    static let defaults: [PagePreset] = [
        PagePreset(name: "Kindle 縦書き・マンガ（← で次へ）", keyCode: 123, keyLabel: "←", delay: 1.2),
        PagePreset(name: "Kindle 横書き（→ で次へ）", keyCode: 124, keyLabel: "→", delay: 1.2),
        PagePreset(name: "PDFビューア（PageDown）", keyCode: 121, keyLabel: "PageDown", delay: 0.8),
        PagePreset(name: "下矢印（↓）", keyCode: 125, keyLabel: "↓", delay: 0.8),
        PagePreset(name: "スペース", keyCode: 49, keyLabel: "Space", delay: 0.8),
    ]
}

/// 修飾キー（⌘⇧⌥⌃）
struct KeyModifiers: OptionSet, Codable, Hashable {
    let rawValue: Int
    init(rawValue: Int) { self.rawValue = rawValue }

    static let command = KeyModifiers(rawValue: 1 << 0)
    static let shift   = KeyModifiers(rawValue: 1 << 1)
    static let option  = KeyModifiers(rawValue: 1 << 2)
    static let control = KeyModifiers(rawValue: 1 << 3)

    init(_ flags: NSEvent.ModifierFlags) {
        var m: KeyModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        self = m
    }

    var cgFlags: CGEventFlags {
        var f: CGEventFlags = []
        if contains(.command) { f.insert(.maskCommand) }
        if contains(.shift) { f.insert(.maskShift) }
        if contains(.option) { f.insert(.maskAlternate) }
        if contains(.control) { f.insert(.maskControl) }
        return f
    }

    var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

enum KeyNames {
    static let special: [UInt16: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑",
        49: "Space", 36: "Return", 76: "Enter", 48: "Tab", 51: "Delete", 53: "Esc",
        116: "PageUp", 121: "PageDown", 115: "Home", 119: "End",
    ]

    static func label(keyCode: UInt16, characters: String?) -> String {
        if let s = special[keyCode] { return s }
        if let c = characters?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty {
            return c.uppercased()
        }
        return "キー\(keyCode)"
    }
}
