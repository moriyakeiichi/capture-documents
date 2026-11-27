import AppKit
import Foundation

struct CaptureSettings {
    var selection: RegionSelection
    var preset: PagePreset
    var targetPID: pid_t
    /// nil ならページ数では止めない
    var pageLimit: Int?
    /// 前のページと同じ画面になったら止める
    var autoStop: Bool
    var format: ImageFormat
}

enum EngineError: LocalizedError {
    case targetGone
    case targetNotFront
    case blackImage
    case imageProcessing

    var errorDescription: String? {
        switch self {
        case .targetGone:
            return "対象アプリが終了しました。"
        case .targetNotFront:
            return "対象アプリを前面に出せませんでした。撮影中はほかのアプリを触らないでください。"
        case .blackImage:
            return "真っ黒な画像しか撮れませんでした。対象アプリが画面収録を禁止しているか、このアプリに「画面収録」の許可がありません。"
        case .imageProcessing:
            return "画像の処理に失敗しました。"
        }
    }
}

/// 「撮る → キーを送る → 待つ」を繰り返す本体
@MainActor
final class CaptureEngine: ObservableObject {
    enum Phase: Equatable {
        case idle
        case preparing
        case running
        case finished(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var isRunning = false
    @Published private(set) var isExporting = false
    /// 書き出しの進み具合（終わったページ数, 全ページ数）
    @Published private(set) var exportProgress: (done: Int, total: Int)?
    @Published private(set) var pageFiles: [URL] = []
    @Published private(set) var lastImage: NSImage?
    /// 撮影後、まだ PDF に書き出していない
    @Published private(set) var hasUnsavedPages = false

    private(set) var pointScale: CGFloat = 2
    private(set) var workDirectory: URL?

    private var task: Task<Void, Never>?
    private var escMonitor: Any?

    /// 念のための上限
    static let hardLimit = 3000

    func start(_ settings: CaptureSettings) {
        guard task == nil else { return }
        isRunning = true
        task = Task { [weak self] in
            await self?.run(settings)
        }
    }

    func stop() {
        task?.cancel()
    }

    func removeLastPage() {
        guard let last = pageFiles.popLast() else { return }
        try? FileManager.default.removeItem(at: last)
        if let prev = pageFiles.last {
            lastImage = NSImage(contentsOf: prev)
        } else {
            lastImage = nil
        }
    }

    func revealImages() {
        if let dir = workDirectory {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
    }

    func exportPDF(to url: URL, ocr: Bool) async throws {
        isExporting = true
        exportProgress = (0, pageFiles.count)
        defer {
            isExporting = false
            exportProgress = nil
        }
        let files = pageFiles
        let scale = pointScale
        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                // 書き出しが終わった後に届いた進み具合は捨てる
                guard let self, self.isExporting else { return }
                self.exportProgress = (done, total)
            }
        }
        try await Task.detached(priority: .userInitiated) {
            try await PDFExporter.export(pages: files, scale: scale, to: url, ocr: ocr, progress: report)
        }.value
        hasUnsavedPages = false
    }

    // MARK: - 撮影ループ

    private func run(_ s: CaptureSettings) async {
        phase = .preparing
        pageFiles = []
        lastImage = nil
        hasUnsavedPages = false
        pointScale = s.selection.scale
        installEscMonitor()

        defer {
            removeEscMonitor()
            task = nil
            isRunning = false
            NSApp.activate()
        }

        do {
            let dir = try makeWorkDirectory()
            workDirectory = dir
            let capturer = try await ScreenCapturer(selection: s.selection)

            try await bringTargetToFront(s.targetPID)
            try await sleep(0.8)
            phase = .running

            var previous: [UInt8]?
            var sameStreak = 0

            while true {
                try Task.checkCancellation()
                let image = try await capturer.capture()
                guard let thumb = ImageCompare.thumbnail(image) else { throw EngineError.imageProcessing }

                if pageFiles.isEmpty, ImageCompare.isBlack(thumb) {
                    throw EngineError.blackImage
                }

                if s.autoStop, let prev = previous, ImageCompare.isSame(prev, thumb) {
                    sameStreak += 1
                    switch sameStreak {
                    case 1:
                        // 描画が遅れているだけかもしれないので、もう少し待って撮り直す
                        try await sleep(s.preset.delay)
                    case 2:
                        // キーを取りこぼしたかもしれないので、もう一度だけ押す
                        try await turnPage(s)
                    default:
                        phase = .finished("最後のページに到達したので止めました（\(pageFiles.count)ページ）")
                        return
                    }
                    continue
                }

                sameStreak = 0
                previous = thumb

                let name = String(format: "page-%04d.%@", pageFiles.count + 1, s.format.fileExtension)
                let url = dir.appendingPathComponent(name)
                try ImageWriter.write(image, to: url, format: s.format)
                pageFiles.append(url)
                hasUnsavedPages = true
                lastImage = NSImage(cgImage: image, size: .zero)

                if let limit = s.pageLimit, pageFiles.count >= limit {
                    phase = .finished("指定の\(limit)ページを撮影しました")
                    return
                }
                if pageFiles.count >= Self.hardLimit {
                    phase = .finished("上限の\(Self.hardLimit)ページに達したので止めました")
                    return
                }

                try await turnPage(s)
            }
        } catch is CancellationError {
            phase = .finished("途中で止めました（\(pageFiles.count)ページ）")
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func turnPage(_ s: CaptureSettings) async throws {
        try await bringTargetToFront(s.targetPID)
        KeySender.send(keyCode: s.preset.keyCode, modifiers: s.preset.modifiers)
        try await sleep(s.preset.delay)
    }

    private func bringTargetToFront(_ pid: pid_t) async throws {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            throw EngineError.targetGone
        }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return }
        _ = app.activate(options: [])
        try await sleep(0.5)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            throw EngineError.targetNotFront
        }
    }

    private func sleep(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
    }

    private func makeWorkDirectory() throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureDocuments", isDirectory: true)
            .appendingPathComponent(formatter.string(from: Date()), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Esc で停止

    private func installEscMonitor() {
        removeEscMonitor()
        // 他のアプリが前面にあるときの Esc（アクセシビリティの許可で受け取れる）
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in self?.stop() }
        }
    }

    private func removeEscMonitor() {
        if let m = escMonitor {
            NSEvent.removeMonitor(m)
        }
        escMonitor = nil
    }
}
