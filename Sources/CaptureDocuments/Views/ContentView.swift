import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: PresetStore
    @StateObject private var engine = CaptureEngine()
    @State private var selector = RegionSelector()

    @State private var region: RegionSelection?
    @State private var apps: [NSRunningApplication] = []
    @State private var targetPID: pid_t?

    @AppStorage("selectedPresetID") private var presetIDString = ""
    @AppStorage("useLimit") private var useLimit = false
    @AppStorage("pageLimit") private var pageLimit = 300
    @AppStorage("autoStop") private var autoStop = true
    @AppStorage("imageFormat") private var formatRaw = ImageFormat.jpeg.rawValue
    @AppStorage("ocrEnabled") private var ocrEnabled = true

    @State private var showEditor = false
    @State private var confirmDiscard = false
    @State private var exportMessage: String?
    @State private var hasScreen = Permissions.hasScreenRecording
    @State private var hasAX = Permissions.hasAccessibility

    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var selectedPreset: PagePreset? {
        store.presets.first { $0.id.uuidString == presetIDString } ?? store.presets.first
    }

    private var canStart: Bool {
        region != nil && targetPID != nil && selectedPreset != nil
            && (autoStop || useLimit) && !engine.isRunning && !engine.isExporting
    }

    var body: some View {
        Form {
            if !hasScreen || !hasAX {
                permissionSection
            }

            Section("1. 撮影範囲") {
                HStack {
                    if let r = region {
                        Text("\(Int(r.displayRect.width)) × \(Int(r.displayRect.height)) ポイント（\(r.displayName)）")
                    } else {
                        Text("未選択").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(region == nil ? "範囲を選ぶ…" : "選び直す…") { pickRegion() }
                        .disabled(engine.isRunning)
                }
                Text("書類を表示した画面の上でドラッグします。対象アプリは自動で選ばれます。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("2. 対象アプリ") {
                HStack {
                    Picker("ページをめくるアプリ", selection: $targetPID) {
                        Text("選択してください").tag(pid_t?.none)
                        ForEach(apps, id: \.processIdentifier) { app in
                            Text(app.localizedName ?? "（名前なし）").tag(Optional(app.processIdentifier))
                        }
                    }
                    Button {
                        refreshApps()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("アプリの一覧を更新")
                }
            }

            Section("3. ページのめくり方") {
                Picker("プリセット", selection: $presetIDString) {
                    ForEach(store.presets) { p in
                        Text(p.name).tag(p.id.uuidString)
                    }
                }
                if let p = selectedPreset {
                    Text("送るキー: \(p.keyDisplay)　待ち時間: \(String(format: "%.1f", p.delay))秒")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("プリセットを編集…") { showEditor = true }
            }

            Section("4. 止め方") {
                Toggle("前のページと同じ画面になったら自動で止める", isOn: $autoStop)
                HStack {
                    Toggle("ページ数で止める", isOn: $useLimit)
                    Spacer()
                    TextField("", value: $pageLimit, format: .number)
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                        .disabled(!useLimit)
                    Stepper("", value: $pageLimit, in: 1...CaptureEngine.hardLimit)
                        .labelsHidden()
                        .disabled(!useLimit)
                    Text("ページ")
                }
                if !autoStop && !useLimit {
                    Text("どちらかをオンにしてください").font(.caption).foregroundStyle(.red)
                }
            }

            Section("5. 画質と文字認識") {
                Picker("保存形式", selection: $formatRaw) {
                    ForEach(ImageFormat.allCases) { f in
                        Text(f.label).tag(f.rawValue)
                    }
                }
                Toggle("PDFに書き出すときに文字認識（OCR）をかける", isOn: $ocrEnabled)
                Text("見た目はそのままで、文字の検索やコピーができるPDFになります。1ページあたり1秒前後かかります。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("撮影") {
                controlArea
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showEditor) {
            PresetEditorView().environmentObject(store)
        }
        .confirmationDialog("まだPDFに書き出していないページがあります。破棄して撮り直しますか？",
                            isPresented: $confirmDiscard) {
            Button("破棄して撮影する", role: .destructive) { startCapture() }
        }
        .onAppear {
            refreshApps()
            if store.presets.first(where: { $0.id.uuidString == presetIDString }) == nil {
                presetIDString = store.presets.first?.id.uuidString ?? ""
            }
        }
        .onReceive(timer) { _ in
            hasScreen = Permissions.hasScreenRecording
            hasAX = Permissions.hasAccessibility
        }
    }

    // MARK: - 部品

    private var permissionSection: some View {
        Section("最初に許可が必要です") {
            permissionRow("画面収録（撮影に必要）", granted: hasScreen) {
                Permissions.requestScreenRecording()
                Permissions.openScreenRecordingSettings()
            }
            permissionRow("アクセシビリティ（キー送信に必要）", granted: hasAX) {
                Permissions.requestAccessibility()
                Permissions.openAccessibilitySettings()
            }
            Text("システム設定でこのアプリをオンにしたら、アプリを一度終了して開き直してください。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func permissionRow(_ title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? Color.green : Color.orange)
            Text(title)
            Spacer()
            if !granted {
                Button("許可する…", action: action)
            }
        }
    }

    @ViewBuilder
    private var controlArea: some View {
        if let status = statusText {
            Text(status.text).foregroundStyle(status.color)
        }

        HStack {
            if engine.isRunning {
                Button("停止（Esc）") { engine.stop() }
                    .keyboardShortcut(.cancelAction)
            } else {
                Button("スタート") {
                    if engine.hasUnsavedPages { confirmDiscard = true } else { startCapture() }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!canStart)
            }
            Spacer()
            Text("\(engine.pageFiles.count) ページ撮影済み").monospacedDigit()
        }

        if let img = engine.lastImage {
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 220)
        }

        if !engine.isRunning && !engine.pageFiles.isEmpty {
            HStack {
                Button(exportButtonTitle) { exportPDF() }
                    .disabled(engine.isExporting)
                Button("最後のページを削除") { engine.removeLastPage() }
                    .disabled(engine.isExporting)
                Spacer()
                Button("画像フォルダを表示") { engine.revealImages() }
            }
        }

        if let m = exportMessage {
            Text(m).font(.caption)
        }
    }

    private var exportButtonTitle: String {
        guard engine.isExporting else { return "PDFに書き出す…" }
        if let p = engine.exportProgress, p.total > 0 {
            return "書き出し中… \(p.done) / \(p.total)"
        }
        return "書き出し中…"
    }

    private var statusText: (text: String, color: Color)? {
        switch engine.phase {
        case .idle: return nil
        case .preparing: return ("準備中…", Color.secondary)
        case .running: return ("撮影中… 止めるときは Esc キー", Color.blue)
        case .finished(let m): return (m, Color.green)
        case .failed(let m): return (m, Color.red)
        }
    }

    // MARK: - 操作

    private func pickRegion() {
        selector.begin { result in
            guard let r = result else { return }
            region = r
            refreshApps()
            let center = CGPoint(x: r.globalRect.midX, y: r.globalRect.midY)
            if let pid = WindowLocator.ownerPID(atCocoaPoint: center),
               apps.contains(where: { $0.processIdentifier == pid }) {
                targetPID = pid
            }
        }
    }

    private func refreshApps() {
        let me = ProcessInfo.processInfo.processIdentifier
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        if let pid = targetPID, !apps.contains(where: { $0.processIdentifier == pid }) {
            targetPID = nil
        }
    }

    private func startCapture() {
        guard Permissions.hasAccessibility else {
            Permissions.requestAccessibility()
            return
        }
        guard let region, let pid = targetPID, let preset = selectedPreset else { return }
        exportMessage = nil
        engine.start(CaptureSettings(
            selection: region,
            preset: preset,
            targetPID: pid,
            pageLimit: useLimit ? max(1, pageLimit) : nil,
            autoStop: autoStop,
            format: ImageFormat(rawValue: formatRaw) ?? .jpeg
        ))
    }

    private func exportPDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        panel.nameFieldStringValue = "capture-\(formatter.string(from: Date())).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            do {
                try await engine.exportPDF(to: url, ocr: ocrEnabled)
                exportMessage = "書き出しました: \(url.lastPathComponent)（\(engine.pageFiles.count)ページ）"
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                exportMessage = "書き出しに失敗しました: \(error.localizedDescription)"
            }
        }
    }
}
