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
final class CompanionAppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var model: AppModel?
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
        guard !terminationApproved, let model else { return .terminateNow }
        Task { await model.requestQuit() }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        connectTask?.cancel()
        host?.shutdown()
        model?.shutdown()
    }

    /// Keys for the open panel and the full-session window, which are key while they are used.
    /// Approvals have none: a card can appear while you type.
    private func sessionMenu() -> NSMenu {
        let menu = NSMenu(title: "Session")
        menu.addItem(withTitle: "New Session", action: #selector(newSession(_:)), keyEquivalent: "n")
        menu.addItem(withTitle: "Stop", action: #selector(stopSession(_:)), keyEquivalent: ".")
        menu.addItem(.separator())
        for number in 1...9 {
            menu.addItem(withTitle: "Session \(number)", action: #selector(openSession(_:)), keyEquivalent: "\(number)").tag = number
        }
        for item in menu.items { item.target = self }
        return menu
    }

    @objc func newSession(_ sender: Any?) {
        guard let model else { return }
        // From the full-session window it must not open the notch too.
        if NSApp.keyWindow is CompanionPanel { model.startSessionFromNotch() } else { Task { await model.newSession(showPanel: false) } }
    }
    @objc func stopSession(_ sender: Any?) { if let model { Task { await model.interrupt() } } }
    @objc func openSession(_ sender: NSMenuItem) {
        if let id = model?.listedSession(sender.tag)?.id { model?.selectSession(id) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let model, !model.page.isWelcome else { return false }
        switch item.action {
        case #selector(stopSession(_:)): return model.current?.isBusy == true
        case #selector(openSession(_:)): return model.listedSession(item.tag) != nil
        default: return true
        }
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
        let sessionItem = NSMenuItem()
        sessionItem.submenu = sessionMenu()
        mainMenu.addItem(sessionItem)
        NSApp.mainMenu = mainMenu
    }
}
