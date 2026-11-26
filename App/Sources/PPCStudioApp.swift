import AppKit
import SwiftUI

@main
struct PPCStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Boot Chime", id: "main") {
            ContentView()
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Install Command Line Tool…") { CommandLineTool.install() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Writes to a closed VNC socket or SSH pipe must fail, not kill the app.
        signal(SIGPIPE, SIG_IGN)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Suspends the guest before quitting so the next launch resumes where it
    /// left off; shuts it down cleanly if it can't be suspended.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let vm = VMController.shared
        guard vm.isRunning else { return .terminateNow }
        Task {
            let suspended = vm.state == .running ? await vm.suspend() : false
            if !suspended {
                await vm.shutDown(timeout: .seconds(60))
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
