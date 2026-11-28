import AppKit
import SwiftUI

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
            return nil
        }
        if monitor == nil { isRecording = false }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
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

    init(initialSelection: UUID?) {
        _selectedID = State(initialValue: initialSelection)
    }

    var body: some View {
        VStack(spacing: 0) {
            Label("ページ送りプリセット", systemImage: "keyboard")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            Divider()

            HStack(spacing: 0) {
                list
                    .frame(width: 254)
                Divider()
                detail
                    .padding(19)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            Divider()
            HStack {
                Button("初期設定に戻す…") {
                    recorder.stop()
                    confirmReset = true
                }
                Spacer()
                Button("完了") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(CaptureTheme.accent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 650, height: 390)
        .onAppear {
            if selectedID == nil { selectedID = store.presets.first?.id }
        }
        .onChange(of: selectedID) { _, _ in recorder.stop() }
        .onDisappear { recorder.stop() }
        .alert("プリセットを初期設定に戻しますか？", isPresented: $confirmReset) {
            Button("初期設定に戻す", role: .destructive) {
                store.resetToDefaults()
                selectedID = store.presets.first?.id
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            List(selection: $selectedID) {
                ForEach(store.presets) { preset in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preset.displayName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(2)
                        Text("\(preset.keyDisplay)  ·  \(preset.validDelay, format: .number.precision(.fractionLength(1))) 秒")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .tag(preset.id)
                }
                .onMove { from, to in store.presets.move(fromOffsets: from, toOffset: to) }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 7) {
                Button(action: addPreset) { Image(systemName: "plus") }
                    .accessibilityLabel("プリセットを追加")
                    .help("プリセットを追加")
                Button(action: removePreset) { Image(systemName: "minus") }
                    .accessibilityLabel("選んだプリセットを削除")
                    .help("選んだプリセットを削除")
                    .disabled(selectedID == nil || store.presets.count <= 1)
                Spacer()
            }
            .padding(10)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let preset = store.presets.first(where: { $0.id == selectedID }) {
            let value = binding(for: preset)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("プリセット名").font(.subheadline.weight(.semibold))
                    TextField("プリセット名", text: value.name).labelsHidden()
                }

                Divider()

                VStack(alignment: .leading, spacing: 7) {
                    Text("送るキー").font(.subheadline.weight(.semibold))
                    HStack {
                        Text(preset.keyDisplay)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                        Spacer()
                        if recorder.isRecording {
                            Button("記録をキャンセル") { recorder.stop() }
                        } else {
                            Button("キーを記録") { startRecording(for: preset.id) }
                        }
                    }
                    if recorder.isRecording {
                        Text("ページ送りに使うキーを押してください。")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("待ち時間").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(preset.validDelay, format: .number.precision(.fractionLength(1))) 秒")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(
                        get: { value.wrappedValue.validDelay },
                        set: { value.delay.wrappedValue = $0 }
                    ), in: PagePreset.delayRange, step: 0.1) { Text("待ち時間") }
                    .labelsHidden()
                    Text("キーを送ってから次のページを撮影するまでの時間です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("編集するプリセットを選んでください。")
                .foregroundStyle(.secondary)
        }
    }

    private func binding(for preset: PagePreset) -> Binding<PagePreset> {
        Binding(
            get: { store.presets.first { $0.id == preset.id } ?? preset },
            set: { value in
                if let index = store.presets.firstIndex(where: { $0.id == preset.id }) {
                    store.presets[index] = value
                }
            }
        )
    }

    private func startRecording(for id: UUID) {
        recorder.record { code, mods, label in
            guard let index = store.presets.firstIndex(where: { $0.id == id }) else { return }
            var preset = store.presets[index]
            preset.keyCode = code
            preset.modifiers = mods
            preset.keyLabel = label
            store.presets[index] = preset
        }
    }

    private func addPreset() {
        let preset = PagePreset(name: "新しいプリセット", keyCode: 124, keyLabel: "→")
        store.presets.append(preset)
        selectedID = preset.id
    }

    private func removePreset() {
        guard let selectedID, store.presets.count > 1,
              let index = store.presets.firstIndex(where: { $0.id == selectedID }) else { return }
        store.presets.remove(at: index)
        self.selectedID = store.presets[min(index, store.presets.count - 1)].id
    }
}
