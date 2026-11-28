import AppKit
import Foundation

struct CaptureSettings {
    struct AutomaticExport {
        let folder: URL
        let ocr: Bool
    }

    var selection: RegionSelection
    var preset: PagePreset
    var targetPID: pid_t
    /// nil ならページ数では止めない
    var pageLimit: Int?
    /// 前のページと同じ画面になったら止める
    var autoStop: Bool
    var format: ImageFormat
    var automaticExport: AutomaticExport? = nil
}

enum EngineError: LocalizedError {
    case targetGone
    case targetNotFront
    case blackImage
    case imageProcessing
    case keyEventCreation
    case busy

    var errorDescription: String? {
        switch self {
        case .targetGone:
            return "対象アプリが終了しました。"
        case .targetNotFront:
            return "対象アプリが前面にありません。書類を表示し、撮影をやり直してください。"
        case .blackImage:
            return "真っ黒な画像しか撮れませんでした。対象アプリが画面収録を禁止しているか、このアプリに「画面収録」の許可がありません。"
        case .imageProcessing:
            return "画像の処理に失敗しました。"
        case .keyEventCreation:
            return "ページ送りのキーを送信できませんでした。"
        case .busy:
            return "実行中の処理が終わってから、もう一度お試しください。"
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
    @Published private(set) var isTesting = false
    @Published private(set) var isExporting = false
    /// 書き出しの進み具合（終わったページ数, 全ページ数）
    @Published private(set) var exportProgress: (done: Int, total: Int)?
    @Published private(set) var pageFiles: [URL] = []
    @Published private(set) var excludedPages: Set<URL> = []
    @Published private(set) var exportedPDF: URL?
    @Published private(set) var automaticExportError: String?

    private var exportedPages: [URL] = []
    private var pointScale: CGFloat = 2
    private var workDirectory: URL?

    private var task: Task<Void, Never>?
    private var escMonitor: Any?

    /// 念のための上限
    static let hardLimit = 3000

    var isBusy: Bool { isRunning || isTesting || isExporting }
    var includedPageCount: Int { pageFiles.count - excludedPages.count }
    var hasUnsavedPages: Bool { !pageFiles.isEmpty && !matchesExport }
    var currentPDF: URL? { matchesExport ? exportedPDF : nil }

    private var pagesToExport: [URL] { pageFiles.filter { !excludedPages.contains($0) } }
    private var matchesExport: Bool { exportedPDF != nil && exportedPages == pagesToExport }

    func start(_ settings: CaptureSettings) {
        guard !isBusy, task == nil else { return }
        automaticExportError = nil
        isRunning = true
        phase = .preparing
        task = Task { [weak self] in
            await self?.run(settings)
        }
    }

    func stop() {
        if isRunning { task?.cancel() }
    }

    func setIncluded(_ included: Bool, page: URL) {
        guard !isBusy, pageFiles.contains(page) else { return }
        if included {
            excludedPages.remove(page)
        } else {
            excludedPages.insert(page)
        }
    }

    func revealImages() {
        if let dir = workDirectory {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
    }

    func testCapture(selection: RegionSelection, targetPID: pid_t) async throws -> NSImage {
        guard !isBusy else { throw EngineError.busy }
        isTesting = true
        defer {
            isTesting = false
            returnToApp(from: targetPID)
        }

        try await prepareTarget(targetPID)
        let capturer = try await ScreenCapturer(selection: selection, targetPID: targetPID)
        let image = try await capture(using: capturer, targetPID: targetPID)
        guard let thumb = ImageCompare.thumbnail(image) else { throw EngineError.imageProcessing }
        guard !ImageCompare.isBlack(thumb) else { throw EngineError.blackImage }
        return NSImage(cgImage: image, size: .zero)
    }

    func exportPDF(to url: URL, ocr: Bool) async throws {
        guard !isBusy else { throw EngineError.busy }
        automaticExportError = nil
        try await writePDF(to: .file(url), ocr: ocr)
    }

    private func writePDF(to destination: PDFExporter.Destination, ocr: Bool) async throws {
        let files = pagesToExport
        let scale = pointScale
        isExporting = true
        exportProgress = (0, files.count)
        defer {
            isExporting = false
            exportProgress = nil
        }
        let report: @Sendable (Int, Int) async -> Void = { [weak self] done, total in
            await self?.updateExportProgress(done: done, total: total)
        }
        // Esc で撮影を中断しても、保存済みのページを書き出せるようにする。
        let url = try await Task.detached(priority: .userInitiated) {
            try await PDFExporter.export(pages: files, scale: scale, to: destination, ocr: ocr, progress: report)
        }.value
        exportedPages = files
        exportedPDF = url
    }

    private func updateExportProgress(done: Int, total: Int) {
        exportProgress = (done, total)
    }

    private func run(_ s: CaptureSettings) async {
        defer { task = nil }

        let previousDirectory = workDirectory
        let stoppedMessage = "撮影を停止しました。"
        do {
            let message = try await capturePages(s)
            phase = .finished(Task.isCancelled ? stoppedMessage : message)
        } catch where Task.isCancelled {
            phase = .finished(stoppedMessage)
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }

        // 最初の1枚を保存するまでは、前回の撮影結果がプレビューに残る。
        guard workDirectory != previousDirectory, let automatic = s.automaticExport else { return }
        do {
            try await writePDF(to: .datedFile(in: automatic.folder), ocr: automatic.ocr)
        } catch {
            automaticExportError = error.localizedDescription
        }
    }

    private func capturePages(_ s: CaptureSettings) async throws -> String {
        installEscMonitor()

        defer {
            removeEscMonitor()
            isRunning = false
            returnToApp(from: s.targetPID)
        }

        var capturedCount = 0
        try await prepareTarget(s.targetPID)
        let capturer = try await ScreenCapturer(selection: s.selection, targetPID: s.targetPID)
        let dir = try makeWorkDirectory()
        defer {
            if capturedCount == 0 { try? FileManager.default.removeItem(at: dir) }
        }

        phase = .running

        var previous: [UInt8]?
        var sameStreak = 0

        while true {
            let image = try await capture(using: capturer, targetPID: s.targetPID)
            guard let thumb = ImageCompare.thumbnail(image) else { throw EngineError.imageProcessing }

            if capturedCount == 0, ImageCompare.isBlack(thumb) {
                throw EngineError.blackImage
            }

            if s.autoStop, let prev = previous, ImageCompare.isSame(prev, thumb) {
                sameStreak += 1
                switch sameStreak {
                case 1:
                    // 描画が遅れているだけかもしれないので、もう少し待って撮り直す
                    try await sleep(s.preset.validDelay)
                case 2:
                    // キーを取りこぼしたかもしれないので、もう一度だけ押す
                    try await turnPage(s)
                default:
                    return "同じ画面が続いたため停止しました。"
                }
                continue
            }

            sameStreak = 0
            previous = thumb

            let name = String(format: "page-%04d.%@", capturedCount + 1, s.format.fileExtension)
            let url = dir.appendingPathComponent(name)
            try await Task.detached(priority: .userInitiated) {
                try ImageWriter.write(image, to: url, format: s.format)
            }.value
            if capturedCount == 0 {
                workDirectory = dir
                pointScale = s.selection.scale
                exportedPDF = nil
                exportedPages = []
                excludedPages = []
                pageFiles = [url]
            } else {
                pageFiles.append(url)
            }
            capturedCount += 1

            if let limit = s.pageLimit, capturedCount >= limit {
                return "指定した\(limit)ページを撮影しました。"
            }
            if capturedCount >= Self.hardLimit {
                return "上限の\(Self.hardLimit)ページに達したため停止しました。"
            }

            try await turnPage(s)
        }
    }

    private func capture(using capturer: ScreenCapturer, targetPID: pid_t) async throws -> CGImage {
        try checkTarget(targetPID)
        let image = try await capturer.capture()
        try checkTarget(targetPID)
        return image
    }

    private func turnPage(_ s: CaptureSettings) async throws {
        try checkTarget(s.targetPID)
        try await KeySender.send(keyCode: s.preset.keyCode, modifiers: s.preset.modifiers, to: s.targetPID)
        try await sleep(s.preset.validDelay)
    }

    private func prepareTarget(_ pid: pid_t) async throws {
        try Task.checkCancellation()
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            throw EngineError.targetGone
        }
        if !app.isActive {
            NSApp.yieldActivation(to: app)
            app.activate(options: [])
        }
        try await sleep(0.8)
        try checkTarget(pid)
    }

    private func checkTarget(_ pid: pid_t) throws {
        try Task.checkCancellation()
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            throw EngineError.targetGone
        }
        guard app.isActive else { throw EngineError.targetNotFront }
    }

    private func returnToApp(from pid: pid_t) {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == pid {
            NSApp.activate()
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
            .appendingPathComponent("\(formatter.string(from: Date()))-\(UUID().uuidString)", isDirectory: true)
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
