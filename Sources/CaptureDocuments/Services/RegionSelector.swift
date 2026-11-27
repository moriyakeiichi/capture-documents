import AppKit

/// 選択した撮影範囲
struct RegionSelection: Equatable {
    var displayID: CGDirectDisplayID
    /// ディスプレイ左上を原点とした範囲（ポイント単位）。ScreenCaptureKit に渡す
    var displayRect: CGRect
    /// Cocoa のグローバル座標（メイン画面の左下が原点）
    var globalRect: CGRect
    /// Retina 倍率（通常 2）
    var scale: CGFloat
    var displayName: String
}

/// 全画面に半透明の幕を出し、ドラッグで範囲を選ばせる
@MainActor
final class RegionSelector {
    private var windows: [NSWindow] = []
    private var completion: ((RegionSelection?) -> Void)?

    func begin(completion: @escaping (RegionSelection?) -> Void) {
        guard windows.isEmpty else { return }
        self.completion = completion

        for screen in NSScreen.screens {
            let window = OverlayWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            // マウス操作の処理中にウインドウを閉じないよう、次の周回で片付ける
            view.onFinish = { [weak self] localRect in
                Task { @MainActor in self?.finish(localRect: localRect, screen: screen) }
            }
            view.onCancel = { [weak self] in
                Task { @MainActor in self?.finish(localRect: nil, screen: screen) }
            }
            window.contentView = view
            window.setFrame(screen.frame, display: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            windows.append(window)
        }
        NSApp.activate()
    }

    private func finish(localRect: CGRect?, screen: NSScreen) {
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        let done = completion
        completion = nil

        guard let local = localRect?.integral,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else {
            done?(nil)
            return
        }

        let frame = screen.frame
        let global = local.offsetBy(dx: frame.minX, dy: frame.minY)
        // Cocoa（左下原点）→ ディスプレイ左上原点
        let displayRect = CGRect(
            x: local.minX,
            y: frame.height - local.maxY,
            width: local.width,
            height: local.height
        )
        done?(RegionSelection(
            displayID: CGDirectDisplayID(number.uint32Value),
            displayRect: displayRect,
            globalRect: global,
            scale: screen.backingScaleFactor,
            displayName: screen.localizedName
        ))
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class SelectionView: NSView {
    var onFinish: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var start: CGPoint?
    private var current: CGRect?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let s = start else { return }
        let p = convert(event.locationInWindow, from: nil)
        current = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let r = current, r.width >= 20, r.height >= 20 {
            onFinish?(r)
        } else {
            start = nil
            current = nil
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.white,
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
        ]

        if let r = current {
            NSColor.clear.setFill()
            r.fill(using: .copy)
            NSColor.systemBlue.setStroke()
            let path = NSBezierPath(rect: r)
            path.lineWidth = 2
            path.stroke()
            let label = "\(Int(r.width)) × \(Int(r.height))" as NSString
            label.draw(at: CGPoint(x: r.minX + 4, y: r.maxY + 6), withAttributes: attrs)
        } else {
            let hint = "撮影したい範囲をドラッグしてください（Esc でキャンセル）" as NSString
            let size = hint.size(withAttributes: attrs)
            hint.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
        }
    }
}

/// 範囲の中心にあるウインドウの持ち主（アプリ）を探す
enum WindowLocator {
    static func ownerPID(atCocoaPoint point: CGPoint) -> pid_t? {
        guard let primary = NSScreen.screens.first else { return nil }
        // CGWindowList の座標はメイン画面の左上が原点
        let cgPoint = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let me = ProcessInfo.processInfo.processIdentifier
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pidNumber = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            let pid = pid_t(pidNumber.int32Value)
            if pid != me, bounds.contains(cgPoint) {
                return pid
            }
        }
        return nil
    }
}
