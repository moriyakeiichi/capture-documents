import Foundation

/// プリセットを ~/Library/Application Support/CaptureDocuments/presets.json に保存する
@MainActor
final class PresetStore: ObservableObject {
    @Published var presets: [PagePreset] {
        didSet { save() }
    }

    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CaptureDocuments", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("presets.json")

        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([PagePreset].self, from: data),
           !list.isEmpty {
            presets = list
        } else {
            presets = PagePreset.defaults
            if !FileManager.default.fileExists(atPath: fileURL.path) { save() }
        }
    }

    func resetToDefaults() {
        presets = PagePreset.defaults
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(presets) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
