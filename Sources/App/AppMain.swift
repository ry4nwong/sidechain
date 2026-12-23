import AppKit
import SidechainEngine
import SwiftUI

@main
struct AppMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Sidechain", id: "main") {
            ContentView()
                .environmentObject(delegate.model)
                .environmentObject(delegate.model.live)
                .frame(minWidth: 1000, minHeight: 700)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1320, height: 840)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        // The laser bench: a second window, so the stage stays in view while a look is built. Opened
        // from the Laser panel. Same model as the main window; the change-only snapshot is enough here.
        Window("Laser bench", id: LaserBenchWindow.sceneID) {
            LaserBenchWindow()
                .environmentObject(delegate.model)
                .environmentObject(delegate.model.controls)
                .frame(minWidth: 780, minHeight: 520)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 860, height: 860)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var startedModel = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Copies in Applications and dist share one running instance. The earlier launch wins,
        // including a simultaneous launch, so the two copies cannot compete for the DMX cable. A
        // copy from before the rename, with the app's earlier identifier, counts as well: it reads
        // the same saved files and would open the same cable.
        let current = NSRunningApplication.current
        let date = current.launchDate ?? .distantFuture
        let existing = EarlierDefaults.everyDomain.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { app in
                guard !app.isTerminated, app.processIdentifier != current.processIdentifier else { return false }
                let otherDate = app.launchDate ?? .distantPast
                return otherDate < date || (otherDate == date && app.processIdentifier < current.processIdentifier)
            }.sorted { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }.first
        if let existing {
            existing.activate()  // macOS 14+: activation no longer takes the "ignoring other apps" option
            NSApp.terminate(nil)
            return
        }
        // Also works when launched as a bare SwiftPM executable.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        startedModel = true
        model.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        if startedModel { model.shutdown() }
    }
}
