import AppKit
import SwiftUI

/// Makes the plain SwiftPM executable behave like a normal Mac app:
/// shows a Dock icon and menu bar, and brings its window to the front.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let studio = Studio()
    private var isWindowClosed = false
    private var isQuitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        guard !StillPacked.isTemporary(Bundle.main.bundleURL) else { return StillPacked.sayWhatToDo() }
        // Before anything else: another copy may be recording right now, and its files are unfinished.
        if let other = OnlyOneCopy.other() {
            OnlyOneCopy.makeWay(for: other)
            return
        }
        // Recordings from before there were projects: owner-only, without what a crash left behind.
        RecordingFiles.cleanUpAtLaunch(bin: .mac)
        // A question to Claude that was still waiting when the app stopped.
        Mailbox().clear()
        Task { await studio.projects.open() }
    }

    func applicationWillTerminate(_ notification: Notification) { studio.directing.stopAsking() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        isWindowClosed = true
        return true
    }

    /// Quitting never costs you a recording, or a video that is being made. With the window closed
    /// there is nothing to go back to, so then a recording is saved without a question.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard !isQuitting else { return .terminateLater }
        if studio.recorder.phase == .recording, !isWindowClosed,
           ask("You are still recording", "If you quit now, the recording stops and is saved.", ["Stop and quit", "Keep recording"]) == 1 {
            return .terminateCancel
        }
        if studio.directing.exportProgress != nil {
            switch ask("Your video isn't finished yet", "If you quit now, it isn't made. Your cut is safe either way.",
                       ["Finish it, then quit", "Quit now"] + (isWindowClosed ? [] : ["Cancel"])) {
            case 0: break
            case 1: studio.directing.cancelExport()
            default: return .terminateCancel
            }
        }
        guard studio.isBusy else { return .terminateNow }
        isQuitting = true
        let before = studio.problems
        Task {
            await studio.finishUp()
            isQuitting = false
            // When something went wrong at the last moment, the window is still there to say what.
            app.reply(toApplicationShouldTerminate: isWindowClosed || studio.problems == before)
        }
        return .terminateLater
    }

    /// Returns which answer you chose, counted from 0. The last one is the way back.
    private func ask(_ question: String, _ text: String, _ answers: [String]) -> Int {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = text
        for answer in answers { alert.addButton(withTitle: answer) }
        if !isWindowClosed { alert.buttons.last?.keyEquivalent = "\u{1b}" }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}

@main
struct CaptureOnlyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window(Brand.name, id: "main") {
            ContentView(studio: appDelegate.studio)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 880)
        .commands { CommandGroup(replacing: .appSettings) { SettingsItem(studio: appDelegate.studio) } }
    }
}

/// Settings in the menu of the app, where Mac apps have it.
private struct SettingsItem: View {
    let studio: Studio

    var body: some View {
        Button("Settings…") { studio.room = .settings }.keyboardShortcut(",").disabled(!studio.canLeave)
    }
}
