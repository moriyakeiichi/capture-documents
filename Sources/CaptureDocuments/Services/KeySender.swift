import Foundation
import CoreGraphics

/// 前面のアプリにキー操作を送る（アクセシビリティの許可が必要）
enum KeySender {
    static func send(keyCode: UInt16, modifiers: KeyModifiers, to pid: pid_t) async throws {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false)
        else { throw EngineError.keyEventCreation }

        // 矢印キーなどに付く既定のフラグは消さず、修飾キーだけ足す
        if !modifiers.isEmpty {
            down.flags = down.flags.union(modifiers.cgFlags)
            up.flags = up.flags.union(modifiers.cgFlags)
        }
        try Task.checkCancellation()
        down.postToPid(pid)
        defer { up.postToPid(pid) }
        try await Task.sleep(for: .milliseconds(30))
    }
}
