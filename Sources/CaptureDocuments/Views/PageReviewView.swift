import ImageIO
import SwiftUI

struct PageReviewView: View {
    @ObservedObject var engine: CaptureEngine
    @Binding var ocrEnabled: Bool
    @Binding var automaticExportEnabled: Bool
    var automaticExportFolder: URL?
    var chooseExportFolder: () -> Void
    var export: () -> Void
    var openPDF: (URL) -> Void

    @State private var selectedPage: URL?

    private var pageIndex: Int? {
        let files = engine.pageFiles
        return selectedPage.flatMap { files.firstIndex(of: $0) } ?? files.indices.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            heading
            preview
            if let pageIndex {
                pageControls(index: pageIndex)
            }
            Divider()
            exportControls
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: engine.isRunning) { _, running in
            if running { selectedPage = nil }
        }
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("ページプレビュー")
                .font(.system(size: 21, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            let count = engine.pageFiles.count
            Text(engine.includedPageCount == count ? "\(count) ページ" : "PDFに含める \(engine.includedPageCount) / \(count) ページ")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var preview: some View {
        ZStack {
            RadialGradient(
                colors: [Color(red: 0.15, green: 0.22, blue: 0.32), CaptureTheme.ink],
                center: .center,
                startRadius: 22,
                endRadius: 420
            )
            PreviewGrid()
                .accessibilityHidden(true)

            if let pageIndex {
                let page = engine.pageFiles[pageIndex]
                PageImage(url: page, number: pageIndex + 1)
                    .id(page)
                    .padding(20)
            } else {
                VStack(spacing: 10) {
                    ZStack {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 67, weight: .thin))
                            .foregroundStyle(CaptureTheme.amber)
                        Image(systemName: "doc.text")
                            .font(.system(size: 27, weight: .light))
                            .foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)
                    .padding(.bottom, 5)
                    Text(engine.isRunning ? "最初のページを撮影中…" : "撮影結果はまだありません")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                    if !engine.isRunning {
                        Text("撮影後に、PDFに含めるページを選べます。")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .multilineTextAlignment(.center)
                .padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func pageControls(index: Int) -> some View {
        let count = engine.pageFiles.count
        let page = engine.pageFiles[index]
        return HStack(spacing: 8) {
            Button {
                selectPage(at: index - 1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("前のページ")
            .help("前のページ")
            .disabled(engine.isRunning || index == 0)

            TextField("ページ番号", value: Binding(
                get: { (pageIndex ?? 0) + 1 },
                set: { selectPage(at: min(max(1, $0), count) - 1) }
            ), format: .number.grouping(.never))
            .labelsHidden()
            .font(.subheadline.monospacedDigit())
            .multilineTextAlignment(.center)
            .frame(width: 47)
            .disabled(engine.isRunning)

            Text("/ \(count)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("全\(count)ページ")

            Button {
                selectPage(at: index + 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("次のページ")
            .help("次のページ")
            .disabled(engine.isRunning || index + 1 == count)

            Spacer()

            Toggle("PDFに含める", isOn: Binding(
                get: { !engine.excludedPages.contains(page) },
                set: { engine.setIncluded($0, page: page) }
            ))
            .toggleStyle(.checkbox)
            .disabled(engine.isBusy)

            Button {
                engine.revealImages()
            } label: {
                Image(systemName: "folder")
            }
            .accessibilityLabel("撮影画像をFinderで表示")
            .help("撮影画像をFinderで表示")
            .disabled(engine.isBusy)
        }
    }

    private var exportControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            automaticExportControls
            HStack {
                Toggle("文字認識（OCR）", isOn: $ocrEnabled)
                    .toggleStyle(.checkbox)
                    .help("文字を検索・コピーできるPDFを作ります")
                    .disabled(engine.isBusy)
                Spacer(minLength: 12)
                Button("PDFに書き出す…", systemImage: "arrow.down.doc", action: export)
                    .keyboardShortcut("s", modifiers: .command)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(CaptureTheme.accent)
                    .disabled(engine.isBusy || engine.includedPageCount == 0)
            }

            if let progress = engine.exportProgress, progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                    Text("書き出し中　\(progress.done) / \(progress.total) ページ")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else if let error = engine.automaticExportError {
                Label("自動保存に失敗しました。\(error)", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let url = engine.currentPDF {
                HStack {
                    Label("保存済み  \(url.lastPathComponent)", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(url.path)
                    Spacer(minLength: 8)
                    Button("PDFを開く") { openPDF(url) }
                        .controlSize(.small)
                        .disabled(engine.isBusy)
                }
            }
        }
    }

    private var automaticExportControls: some View {
        HStack {
            Toggle("撮影終了後にPDFを自動保存", isOn: $automaticExportEnabled)
                .toggleStyle(.checkbox)
                .fixedSize(horizontal: true, vertical: false)
                .help("Escで途中停止した場合も、今回撮影したページを保存します")
            if automaticExportEnabled {
                Spacer(minLength: 8)
                Button(action: chooseExportFolder) {
                    Label(automaticExportFolder?.lastPathComponent ?? "保存先を選ぶ…", systemImage: "folder")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .accessibilityLabel("PDFの自動保存先を選ぶ")
                .accessibilityValue(automaticExportFolder?.path ?? "未選択")
                .help(automaticExportFolder?.path ?? "PDFの自動保存先を選ぶ")
            }
        }
        .disabled(engine.isBusy)
    }

    private func selectPage(at index: Int) {
        guard engine.pageFiles.indices.contains(index) else { return }
        selectedPage = engine.pageFiles[index]
    }
}

private struct PreviewGrid: View {
    var body: some View {
        Canvas { context, size in
            let spacing = 26.0
            var grid = Path()
            for x in stride(from: size.width.truncatingRemainder(dividingBy: spacing) / 2, to: size.width, by: spacing) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: size.height.truncatingRemainder(dividingBy: spacing) / 2, to: size.height, by: spacing) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(0.065)), lineWidth: 0.5)
        }
    }
}

private struct PageImage: View {
    let url: URL
    let number: Int

    @State private var image: CGImage?
    @State private var loaded = false

    var body: some View {
        Group {
            if let image {
                Image(image, scale: 1, label: Text("撮影した\(number)ページ目"))
                    .resizable()
                    .scaledToFit()
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            } else if loaded {
                Label("画像を読み込めませんでした", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.white)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
                    .accessibilityLabel("画像を読み込み中")
            }
        }
        .task {
            let result = await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1800,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            image = result
            loaded = true
        }
    }
}
