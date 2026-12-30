import SwiftUI

@main
struct OrchidApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Orchid", id: "main") {
            RootView(model: model)
                .frame(minWidth: 520, minHeight: 420)
                .task { delegate.model = model; await model.start(); if Bench.isOn { await Bench().run(model) } else if DemoCalendarSource.isOn { await Film.run(model) } }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1380, height: 860)
        .commands { OrchidCommands(model: model) }

        Settings { SettingsView(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationDidFinishLaunching(_ notification: Notification) { Nudges.shared.begin() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// A change on its way is waited for, and a question gets its answer first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnfinished else { return .terminateNow }
        guard model.isSaving else { return .terminateCancel }
        Task { let why = await model.settle(for: 15); sender.reply(toApplicationShouldTerminate: why != "") }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { model?.store.flush() }
}

struct OrchidCommands: Commands {
    let model: AppModel
    var body: some Commands {
        CommandGroup(after: .appInfo) { Button("Check for Updates…") { model.updater.check(asked: true) } }
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoName ?? "Undo") {
                // While typing, Command Z belongs to the text.
                if let text = NSApp.keyWindow?.firstResponder as? NSText { text.undoManager?.undo() } else { model.undo() }
            }.keyboardShortcut("z")
        }
        CommandGroup(replacing: .saveItem) {}
        CommandGroup(before: .toolbar) {
            Button(model.sidebarShown ? "Hide Sidebar" : "Show Sidebar") { model.toggleSidebar() }.keyboardShortcut("s")
            Button(model.tasksShown ? "Hide Tasks" : "Show Tasks") { model.toggleTasks() }
            Divider()
            Button("Week") { model.show(.week) }
            Button("Month") { model.show(.month) }
            Button("Today") { model.goToday() }
            Divider()
            Button("Taller Hours") { model.changeHours(-1) }.keyboardShortcut("+").disabled(!model.canChangeHours || model.hourLevel == 0)
            Button("Shorter Hours") { model.changeHours(1) }.keyboardShortcut("-").disabled(!model.canChangeHours || model.hourLevel == GridMetrics.levels.count - 1)
            Divider()
            Button("Present") { model.present() }
            Button("Join Video Call") { model.joinNext() }.keyboardShortcut("j")
            Divider()
        }
    }
}
