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
                .frame(minWidth: 540, minHeight: 680)
        }
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
