import Foundation
import CoreGraphics

/// 前面のアプリにキー操作を送る（アクセシビリティの許可が必要）
enum KeySender {
    static func send(keyCode: UInt16, modifiers: KeyModifiers) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false)
        else { return }

        // 矢印キーなどに付く既定のフラグは消さず、修飾キーだけ足す
        if !modifiers.isEmpty {
            down.flags = down.flags.union(modifiers.cgFlags)
            up.flags = up.flags.union(modifiers.cgFlags)
        }
        down.post(tap: .cghidEventTap)
        usleep(30_000)
        up.post(tap: .cghidEventTap)
    }
}
