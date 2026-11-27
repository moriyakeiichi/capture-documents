import SwiftUI
import AppKit

/// 押したキーをそのまま記録する
@MainActor
final class KeyRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    private var monitor: Any?

    func record(_ completion: @escaping (UInt16, KeyModifiers, String) -> Void) {
        stop()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let mods = KeyModifiers(event.modifierFlags)
            let label = KeyNames.label(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers)
            completion(event.keyCode, mods, label)
            self?.stop()
            return nil // このキー入力はほかに渡さない
        }
    }

    func stop() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
        }
        monitor = nil
        isRecording = false
    }
}

struct PresetEditorView: View {
    @EnvironmentObject private var store: PresetStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = KeyRecorder()
    @State private var selectedID: UUID?
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                List(selection: $selectedID) {
                    ForEach(store.presets) { p in
                        Text(p.name).tag(p.id)
                    }
                    .onMove { from, to in
                        store.presets.move(fromOffsets: from, toOffset: to)
                    }
                }
                .frame(width: 240)

                Divider()

                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            Divider()

            HStack {
                Button { addPreset() } label: { Image(systemName: "plus") }
                    .help("プリセットを追加")
                Button { removePreset() } label: { Image(systemName: "minus") }
                    .help("選んだプリセットを削除")
                    .disabled(selectedID == nil || store.presets.count <= 1)
                Button("初期設定に戻す") { confirmReset = true }
                Spacer()
                Button("閉じる") {
                    recorder.stop()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 640, height: 400)
        .onAppear { selectedID = store.presets.first?.id }
        .onDisappear { recorder.stop() }
        .confirmationDialog("プリセットを初期設定に戻しますか？", isPresented: $confirmReset) {
            Button("初期設定に戻す", role: .destructive) {
                store.resetToDefaults()
                selectedID = store.presets.first?.id
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let id = selectedID, let idx = store.presets.firstIndex(where: { $0.id == id }) {
            Form {
                TextField("名前", text: $store.presets[idx].name)

                LabeledContent("送るキー") {
                    HStack {
                        Text(store.presets[idx].keyDisplay)
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary))
                        Button(recorder.isRecording ? "キーを押してください…" : "キーを記録") {
                            startRecording(for: id)
                        }
                    }
                }

                LabeledContent("待ち時間") {
                    HStack {
                        Slider(value: $store.presets[idx].delay, in: 0.2...5.0, step: 0.1)
                        Text(String(format: "%.1f 秒", store.presets[idx].delay))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }

                Text("待ち時間は、キーを押してから撮影するまでの時間です。ページが切り替わるアニメーションより長めにしてください。短すぎると、めくり途中の画面が写ったり、同じページと誤判定して止まったりします。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .formStyle(.grouped)
        } else {
            Text("左の一覧からプリセットを選んでください")
                .foregroundStyle(.secondary)
                .padding()
        }
    }

    private func startRecording(for id: UUID) {
        recorder.record { code, mods, label in
            guard let i = store.presets.firstIndex(where: { $0.id == id }) else { return }
            store.presets[i].keyCode = code
            store.presets[i].modifiers = mods
            store.presets[i].keyLabel = label
        }
    }

    private func addPreset() {
        let p = PagePreset(name: "新しいプリセット", keyCode: 124, keyLabel: "→", delay: 1.0)
        store.presets.append(p)
        selectedID = p.id
    }

    private func removePreset() {
        guard let id = selectedID, store.presets.count > 1 else { return }
        store.presets.removeAll { $0.id == id }
        selectedID = store.presets.first?.id
    }
}
