import Foundation
import CoreGraphics
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case displayNotFound
    case regionOutsideDisplay

    var errorDescription: String? {
        switch self {
        case .displayNotFound:
            return "選んだ範囲のディスプレイが見つかりません。範囲を選び直してください。"
        case .regionOutsideDisplay:
            return "選んだ範囲がディスプレイからはみ出しています。範囲を選び直してください。"
        }
    }
}

/// ScreenCaptureKit で指定範囲を 1 枚撮る。自分のアプリのウインドウは写さない
final class ScreenCapturer {
    private let filter: SCContentFilter
    private let configuration: SCStreamConfiguration

    init(selection: RegionSelection) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == selection.displayID }) else {
            throw CaptureError.displayNotFound
        }
        let rect = selection.displayRect
        let displayBounds = CGRect(x: 0, y: 0, width: display.width, height: display.height)
        guard !rect.isEmpty, displayBounds.contains(rect) else { throw CaptureError.regionOutsideDisplay }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let mine = content.applications.filter { $0.processID == myPID }
        filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])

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
