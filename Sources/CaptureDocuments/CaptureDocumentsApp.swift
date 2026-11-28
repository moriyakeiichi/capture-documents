import SwiftUI
import AppKit

@main
struct CaptureDocumentsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = PresetStore()

    var body: some Scene {
        Window("ページ自動キャプチャ", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 800, minHeight: 570)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 700)
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
