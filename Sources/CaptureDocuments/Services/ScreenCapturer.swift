import Foundation
import CoreGraphics
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case displayNotFound
    case regionOutsideDisplay
    case targetWindowNotFound

    var errorDescription: String? {
        switch self {
        case .displayNotFound:
            return "選んだ範囲のディスプレイが見つかりません。範囲を選び直してください。"
        case .regionOutsideDisplay:
            return "選んだ範囲がディスプレイからはみ出しています。範囲を選び直してください。"
        case .targetWindowNotFound:
            return "撮影範囲に対象アプリのウインドウが見つかりません。書類を表示して範囲を選び直してください。"
        }
    }
}

/// ScreenCaptureKit で指定範囲内の対象アプリを 1 枚撮る
final class ScreenCapturer {
    private let filter: SCContentFilter
    private let configuration: SCStreamConfiguration

    init(selection: RegionSelection, targetPID: pid_t) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == selection.displayID }) else {
            throw CaptureError.displayNotFound
        }
        let rect = selection.displayRect
        let displayBounds = CGRect(x: 0, y: 0, width: display.width, height: display.height)
        guard !rect.isEmpty, displayBounds.contains(rect) else { throw CaptureError.regionOutsideDisplay }

        let globalRect = rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        let windows = content.windows.filter { $0.owningApplication?.processID == targetPID }
        guard let target = content.applications.first(where: { $0.processID == targetPID }),
              windows.contains(where: { $0.frame.intersects(globalRect) }) else {
            throw CaptureError.targetWindowNotFound
        }
        filter = SCContentFilter(display: display, including: [target], exceptingWindows: [])
        if #available(macOS 14.2, *) { filter.includeMenuBar = false }

        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = Int((rect.width * selection.scale).rounded())
        config.height = Int((rect.height * selection.scale).rounded())
        config.scalesToFit = false
        config.showsCursor = false
        config.captureResolution = .best
        configuration = config
    }

    func capture() async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
