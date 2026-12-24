import AppKit
import Darwin

@main
enum NotchCompanionEntry {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == OpenCodeSupervisor.flag {
            exit(OpenCodeSupervisor.run(arguments: CommandLine.arguments))
        }
        if CommandLine.arguments.dropFirst().first == DelegationBridge.flag {
            exit(DelegationBridge.run())
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = CompanionAppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class CompanionAppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    private var host: NativeHost?
    private var connectTask: Task<Void, Never>?
    private var terminationApproved = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        let model = AppModel()
        self.model = model
        model.terminateApplication = { [weak self] in
            self?.terminationApproved = true
            NSApp.terminate(nil)
        }
        host = NativeHost(model: model)
        SystemNotifications.shared.install { [weak model] id in model?.openSessionFromNotch(id) }
        connectTask = Task { await model.connect() }
        if CommandLine.arguments.contains("--open") { host?.show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        host?.show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Idle, it quits at once: answering "cancel" first can call off a logout or restart.
        guard !terminationApproved, let model, model.hasActiveWork else { return .terminateNow }
        Task { await model.requestQuit() }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        connectTask?.cancel()
        host?.shutdown()
        model?.shutdown()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu()
        applicationMenu.addItem(withTitle: "Quit Notch Companion", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let plain = edit.addItem(withTitle: "Paste as Plain Text", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
        plain.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        // Find in the full-session window's conversation; the nonactivating notch has none.
        let findItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let find = NSMenu(title: "Find")
        find.addItem(withTitle: "Find…", action: #selector(NativeHost.showTranscriptFind(_:)), keyEquivalent: "f")
        find.addItem(withTitle: "Find Next", action: #selector(NativeHost.findNextInTranscript(_:)), keyEquivalent: "g")
        let previous = find.addItem(withTitle: "Find Previous", action: #selector(NativeHost.findPreviousInTranscript(_:)), keyEquivalent: "g")
        previous.keyEquivalentModifierMask = [.command, .shift]
        findItem.submenu = find
        edit.addItem(findItem)
        editItem.submenu = edit
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }
}
