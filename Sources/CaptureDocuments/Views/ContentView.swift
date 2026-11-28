import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum CaptureTheme {
    static let ink = Color(red: 0.07, green: 0.11, blue: 0.18)
    static let amber = Color(red: 1, green: 0.70, blue: 0.43)
    static let accent = Color(red: 0.65, green: 0.27, blue: 0.13)
}

struct ContentView: View {
    @EnvironmentObject private var store: PresetStore
    @StateObject private var engine = CaptureEngine()
    @State private var selector = RegionSelector()

    @State private var region: RegionSelection?
    @State private var apps: [NSRunningApplication] = []
    @State private var targetPID: pid_t?
    @State private var isSelectingRegion = false

    @AppStorage("selectedPresetID") private var presetIDString = ""
    @AppStorage("useLimit") private var useLimit = false
    @AppStorage("pageLimit") private var pageLimit = 300
    @AppStorage("autoStop") private var autoStop = true
    @AppStorage("imageFormat") private var formatRaw = ImageFormat.jpeg.rawValue
    @AppStorage("ocrEnabled") private var ocrEnabled = true
    @AppStorage("automaticPDFExport") private var automaticExportEnabled = false
    @AppStorage("automaticPDFExportFolder") private var automaticExportPath = ""

    @State private var limitInput: String?
    @State private var hasScreen = Permissions.hasScreenRecording
    @State private var hasAX = Permissions.hasAccessibility
    @State private var showEditor = false
    @State private var confirmDiscard = false
    @State private var trial: TrialCapture?
    @State private var errorMessage: String?

    private var selectedPreset: PagePreset? {
        store.presets.first { $0.id.uuidString == presetIDString } ?? store.presets.first
    }

    private var setupLocked: Bool { engine.isBusy || isSelectingRegion }
    private var needsPermissions: Bool { !hasScreen || !hasAX }
    private let pageLimits = 1...CaptureEngine.hardLimit

    private var automaticExportFolder: URL? {
        guard !automaticExportPath.isEmpty else { return nil }
        return URL(fileURLWithPath: automaticExportPath, isDirectory: true)
    }

    private var validPageLimit: Int? {
        let input = (limitInput ?? String(pageLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input
        guard let value = Int(normalized), pageLimits.contains(value) else { return nil }
        return value
    }

    private var captureProblem: String? {
        if needsPermissions { return "撮影に必要な許可を設定してください。" }
        if region == nil { return "書類を表示して、撮影範囲を選んでください。" }
        if targetPID == nil { return "ページをめくるアプリを選んでください。" }
        if selectedPreset == nil { return "ページ送りのプリセットを選んでください。" }
        if !autoStop && !useLimit { return "停止条件を1つ以上選んでください。" }
        if useLimit && validPageLimit == nil { return "上限は1〜\(CaptureEngine.hardLimit)ページです。" }
        if automaticExportEnabled && automaticExportFolder == nil { return "PDFの自動保存先を選んでください。" }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                settingsPane
                    .frame(width: 334)
                Divider()
                PageReviewView(
                    engine: engine,
                    ocrEnabled: $ocrEnabled,
                    automaticExportEnabled: $automaticExportEnabled,
                    automaticExportFolder: automaticExportFolder,
                    chooseExportFolder: chooseExportFolder,
                    export: exportPDF,
                    openPDF: openPDF
                )
                .disabled(isSelectingRegion)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            pageLimit = min(max(pageLimit, pageLimits.lowerBound), pageLimits.upperBound)
            refreshEnvironment()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshEnvironment()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            refreshApps()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            refreshApps()
        }
        .sheet(isPresented: $showEditor) {
            PresetEditorView(initialSelection: selectedPreset?.id).environmentObject(store)
        }
        .sheet(item: $trial) { sample in
            trialSheet(sample)
        }
        .alert("現在の撮影結果を置き換えますか？", isPresented: $confirmDiscard) {
            Button("撮影する", role: .destructive, action: startCapture)
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("PDFに書き出していない変更があります。")
        }
        .alert("処理を完了できませんでした", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 42, height: 42)
                .accessibilityHidden(true)
            Text("ページ自動キャプチャ")
                .font(.system(size: 21, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.top, 19)
        .padding(.bottom, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var settingsPane: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    Text("撮影設定")
                        .font(.system(size: 17, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if needsPermissions {
                        permissions
                    }
                    sourceControls
                    Divider()
                    presetControls
                    Divider()
                    stopControls
                    Divider()
                    formatPicker
                }
                .padding(22)
            }
            .disabled(setupLocked)
            Divider()
            captureFooter
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("撮影に必要な許可", systemImage: "lock")
                .font(.subheadline.weight(.semibold))
            if !hasScreen {
                permissionRow("画面収録") {
                    Permissions.requestScreenRecording()
                    Permissions.openScreenRecordingSettings()
                }
            }
            if !hasAX {
                permissionRow("アクセシビリティ") {
                    Permissions.requestAccessibility()
                    Permissions.openAccessibilitySettings()
                }
            }
            if !hasScreen {
                Text("画面収録を許可したら、アプリを開き直してください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    private func permissionRow(_ title: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer(minLength: 4)
            Button("設定を開く…", action: action)
                .controlSize(.small)
                .accessibilityLabel("\(title)の設定を開く")
        }
    }

    private var sourceControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                fieldHeading("撮影範囲")
                Spacer()
                Button("試し撮り", systemImage: "camera", action: testCapture)
                    .controlSize(.small)
                    .disabled(!hasScreen || region == nil || targetPID == nil)
                    .help("選んだ範囲を1枚撮り、写り具合を確認します")
            }
            Button(action: pickRegion) {
                HStack(spacing: 10) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 18, weight: .medium))
                    VStack(alignment: .leading, spacing: 3) {
                        if let region {
                            Text("\(Int(region.displayRect.width)) × \(Int(region.displayRect.height)) pt")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            Text(region.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("範囲を選ぶ…")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: region == nil ? "arrow.up.right" : "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)
            }
            .controlSize(.large)
            .accessibilityLabel(region == nil ? "撮影範囲を選ぶ" : "撮影範囲を選び直す")
            .accessibilityValue(region.map { "\($0.displayName)、\(Int($0.displayRect.width)) × \(Int($0.displayRect.height)) ポイント" } ?? "未選択")

            HStack {
                Text("対象アプリ")
                    .font(.subheadline)
                Spacer(minLength: 6)
                Picker("対象アプリ", selection: $targetPID) {
                    Text("アプリを選択").tag(nil as pid_t?)
                    ForEach(apps, id: \.processIdentifier) { app in
                        Text(app.localizedName ?? "名前のないアプリ").tag(Optional(app.processIdentifier))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 178)
                Button(action: refreshApps) {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("アプリの一覧を更新")
                .help("アプリの一覧を更新")
            }
        }
    }

    private var presetControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                fieldHeading("ページ送り")
                Spacer()
                Button("プリセットを編集…") { showEditor = true }
                    .controlSize(.small)
            }
            Picker("ページ送りのプリセット", selection: Binding(
                get: { selectedPreset?.id.uuidString ?? "" },
                set: { presetIDString = $0 }
            )) {
                ForEach(store.presets) { preset in
                    Text(preset.displayName).tag(preset.id.uuidString)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            if let preset = selectedPreset {
                HStack(spacing: 8) {
                    Text(preset.keyDisplay)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    Text("\(preset.validDelay, format: .number.precision(.fractionLength(1))) 秒待つ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var stopControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            fieldHeading("停止条件")
            Toggle("同じ画面が続いたら停止", isOn: $autoStop)
            HStack(spacing: 7) {
                Toggle("上限ページ数を指定", isOn: $useLimit)
                Spacer(minLength: 3)
                TextField("上限ページ数", text: Binding(
                    get: { limitInput ?? String(pageLimit) },
                    set: { value in
                        limitInput = value
                        if let limit = validPageLimit { pageLimit = limit }
                    }
                ))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 52)
                .disabled(!useLimit)
                Stepper("上限ページ数を調整", value: Binding(
                    get: { validPageLimit ?? min(max(pageLimit, pageLimits.lowerBound), pageLimits.upperBound) },
                    set: { limit in
                        pageLimit = limit
                        limitInput = nil
                    }
                ), in: pageLimits)
                .labelsHidden()
                .disabled(!useLimit)
                Text("ページ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if useLimit && validPageLimit == nil {
                Text("1〜\(CaptureEngine.hardLimit)の整数を入力してください。")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .toggleStyle(.checkbox)
    }

    private var formatPicker: some View {
        HStack {
            fieldHeading("画像形式")
            Spacer(minLength: 8)
            Picker("撮影画像の保存形式", selection: $formatRaw) {
                ForEach(ImageFormat.allCases) { format in
                    Text(format.label).tag(format.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 142)
            .help("JPEGはファイルを小さく、PNGは画質を保って保存します")
        }
    }

    private func fieldHeading(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var captureFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            let status = captureStatus
            Label(status.text, systemImage: status.icon)
                .font(.caption)
                .foregroundStyle(status.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)

            if engine.isRunning {
                Button {
                    engine.stop()
                } label: {
                    Label("撮影を停止", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
                .tint(CaptureTheme.accent)
                .controlSize(.large)
            } else {
                Button {
                    refreshEnvironment()
                    guard captureProblem == nil else { return }
                    if engine.hasUnsavedPages { confirmDiscard = true } else { startCapture() }
                } label: {
                    Label("撮影を開始", systemImage: "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.return, modifiers: [.command])
                .buttonStyle(.borderedProminent)
                .tint(CaptureTheme.accent)
                .controlSize(.large)
                .disabled(setupLocked || captureProblem != nil)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var captureStatus: (text: String, icon: String, color: Color) {
        if engine.isTesting { return ("試し撮り中…", "camera", .secondary) }
        if isSelectingRegion { return ("ドラッグして範囲を選んでください。", "viewfinder", .secondary) }
        if engine.isExporting { return ("PDFを書き出しています。", "doc.badge.arrow.up", .secondary) }
        switch engine.phase {
        case .idle:
            if let problem = captureProblem { return (problem, "info.circle", .secondary) }
            return ("撮影を開始できます。", "checkmark.circle", .secondary)
        case .preparing:
            return ("対象アプリを表示しています。", "hourglass", .secondary)
        case .running:
            return ("撮影中　Esc で停止", "record.circle", CaptureTheme.accent)
        case .finished(let message):
            if let problem = captureProblem { return (problem, "info.circle", .secondary) }
            return (message, "checkmark.circle", .secondary)
        case .failed(let message):
            return (message, "exclamationmark.circle", .red)
        }
    }

    private func pickRegion() {
        guard !setupLocked else { return }
        let window = NSApp.keyWindow
        isSelectingRegion = true
        window?.orderOut(nil)
        selector.begin { selection in
            if let selection {
                region = selection
                refreshApps()
                let center = CGPoint(x: selection.globalRect.midX, y: selection.globalRect.midY)
                let owner = WindowLocator.ownerPID(atCocoaPoint: center)
                targetPID = apps.first { $0.processIdentifier == owner }?.processIdentifier
            }
            window?.makeKeyAndOrderFront(nil)
            isSelectingRegion = false
        }
    }

    private func refreshEnvironment() {
        refreshApps()
        hasScreen = Permissions.hasScreenRecording
        hasAX = Permissions.hasAccessibility
    }

    private func refreshApps() {
        let me = ProcessInfo.processInfo.processIdentifier
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me && !$0.isTerminated }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
        if let targetPID, !apps.contains(where: { $0.processIdentifier == targetPID }) {
            self.targetPID = nil
        }
    }

    private func testCapture() {
        refreshEnvironment()
        guard !setupLocked, hasScreen, let region, let targetPID else { return }
        Task {
            do {
                let image = try await engine.testCapture(selection: region, targetPID: targetPID)
                trial = TrialCapture(image: image, displayName: region.displayName)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startCapture() {
        refreshEnvironment()
        guard !setupLocked, captureProblem == nil,
              let region, let targetPID, let selectedPreset else { return }
        var automaticExport: CaptureSettings.AutomaticExport?
        if automaticExportEnabled, let folder = automaticExportFolder {
            let files = FileManager.default
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: folder.path, isDirectory: &isDirectory),
                  isDirectory.boolValue, files.isWritableFile(atPath: folder.path) else {
                errorMessage = "PDFの自動保存先を利用できません。書き込み可能なフォルダを選び直してください。"
                return
            }
            automaticExport = .init(folder: folder, ocr: ocrEnabled)
        }
        engine.start(CaptureSettings(
            selection: region,
            preset: selectedPreset,
            targetPID: targetPID,
            pageLimit: useLimit ? validPageLimit : nil,
            autoStop: autoStop,
            format: ImageFormat(rawValue: formatRaw) ?? .jpeg,
            automaticExport: automaticExport
        ))
    }

    private func chooseExportFolder() {
        guard !setupLocked else { return }
        let panel = NSOpenPanel()
        panel.title = "PDFの自動保存先を選ぶ"
        panel.prompt = "選択"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = automaticExportFolder
        if panel.runModal() == .OK, let folder = panel.url {
            automaticExportPath = folder.path
        }
    }

    private func exportPDF() {
        guard !setupLocked, engine.includedPageCount > 0 else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = PDFExporter.suggestedFilename()
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let ocr = ocrEnabled
        Task {
            do {
                try await engine.exportPDF(to: url, ocr: ocr)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openPDF(_ url: URL) {
        if !NSWorkspace.shared.open(url) {
            errorMessage = "保存したPDFを開けませんでした。移動または削除されていないか確認してください。"
        }
    }

    private func trialSheet(_ sample: TrialCapture) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("試し撮り").font(.title2.weight(.semibold))
                    Text("\(sample.displayName) · 撮影範囲の確認用")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("閉じる") { trial = nil }
                    .keyboardShortcut(.defaultAction)
            }
            Image(nsImage: sample.image)
                .resizable()
                .scaledToFit()
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CaptureTheme.ink, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("試し撮りした画像")
        }
        .padding(22)
        .frame(width: 620, height: 500)
    }
}

private struct TrialCapture: Identifiable {
    let id = UUID()
    let image: NSImage
    let displayName: String
}
