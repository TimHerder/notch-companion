import AppKit
import SwiftUI
import XCTest
@testable import NotchCompanion

/// Keys inside the open panel: the Session menu, and digits and Return in a question.
@MainActor final class PanelKeysTests: XCTestCase {
    private final class Transport: RuntimeTransport {
        var onEvent: ((String, [String: Any]) -> Void)?
        var onConnectionChange: ((Bool, String?) -> Void)?
        var calls: [(String, [String: Any])] = []
        func connect() async throws {}
        func disconnect() {}
        func request(_ method: String, params: [String: Any]) async throws -> [String: Any] { calls.append((method, params)); return [:] }
    }
    private var folder: URL!
    private var suite = ""
    private var preferences: UserDefaults!
    private var transport: Transport!
    private var model: AppModel!

    override func setUp() async throws {
        _ = NSApplication.shared
        suite = "NotchCompanionTests.keys.\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        preferences = UserDefaults(suiteName: suite)!
        transport = Transport()
        model = AppModel(storageURL: folder.appendingPathComponent("sessions.json"), playsSounds: false, client: transport, preferences: preferences)
        model.reducedMotion = true
    }
    override func tearDown() async throws {
        model.shutdown()
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    func testNumbersFollowTheListAsShown() {
        model.sessions = ["a", "b", "c"].map { CompanionSession(id: $0, title: "Session \($0)", state: .working, workspacePath: "/tmp/" + ($0 == "b" ? "two" : "one")) }
        XCTAssertEqual((1...4).map { model.listedSession($0)?.id }, ["a", "c", "b", nil], "Grouped by project")
        model.sessions[1].isPinned = true
        XCTAssertEqual((1...3).map { model.listedSession($0)?.id }, ["b", "a", "c"], "Pinned first")
        model.sessionSearch = "session c"
        XCTAssertEqual((1...2).map { model.listedSession($0)?.id }, ["c", nil], "A search narrows both")
        XCTAssertNil(model.listedSession(0))
    }

    /// Hosts the real question card and types into its window as the keyboard does.
    private func asking(_ request: PendingRequest) async throws -> NSWindow {
        model.sessions = [CompanionSession(id: "s", runtimeID: "live", state: .waiting, parentTurnComplete: false)]
        model.currentID = "s"
        model.requests = [request]
        let hosting = NSHostingView(rootView: RequestView(model: model, request: request).frame(width: 500, height: 320))
        let window = KeyWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 500, height: 320), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        try await settle(window)
        return window
    }
    private final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true } }
    private func settle(_ window: NSWindow) async throws {
        for _ in 0..<6 { window.contentView?.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(30)) }
    }
    private func type(_ key: String, code: UInt16, in window: NSWindow) async throws {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, characters: key,
                                                            charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)))
        }
        try await settle(window)
    }
    private var answers: [[String: Any]] { transport.calls.filter { $0.0.hasSuffix(".respond") }.map(\.1) }

    func testDigitsChooseAndReturnReplies() async throws {
        let window = try await asking(PendingRequest(id: "q", kind: .clarification, title: "Which one?", detail: "", choices: ["Red", "Green", "Blue"], sessionID: "live"))
        defer { window.close() }
        try await type("\r", code: 36, in: window)
        XCTAssertTrue(answers.isEmpty, "Return sends nothing before a choice")
        try await type("2", code: 19, in: window)
        XCTAssertTrue(answers.isEmpty, "A digit only chooses")
        try await type("\r", code: 36, in: window)
        XCTAssertEqual(answers.count, 1)
        XCTAssertTrue("\(answers)".contains("Green") && !"\(answers)".contains("Red"), "\(answers)")
    }

    func testDigitsToggleSeveralChoices() async throws {
        let window = try await asking(PendingRequest(id: "q", kind: .clarification, title: "Which ones?", detail: "", choices: ["Red", "Green", "Blue"], sessionID: "live", multiSelect: true))
        defer { window.close() }
        for (key, code) in [("1", 18), ("2", 19), ("3", 20), ("2", 19)] as [(String, UInt16)] { try await type(key, code: code, in: window) }
        try await type("\r", code: 36, in: window)
        XCTAssertTrue("\(answers)".contains("Red") && "\(answers)".contains("Blue") && !"\(answers)".contains("Green"), "\(answers)")
    }

    func testADigitTypedIntoAnAnswerIsTextAndChoosesNothing() async throws {
        let window = try await asking(PendingRequest(id: "q", kind: .clarification, title: "How many?", detail: "", choices: [], sessionID: "live"))
        defer { window.close() }
        func field(in view: NSView?) -> NSView? { view.flatMap { view in view is NSTextField || view is NSTextView ? view : view.subviews.lazy.compactMap { field(in: $0) }.first } }
        let input = try XCTUnwrap(field(in: window.contentView))
        XCTAssertTrue(window.makeFirstResponder(input))
        try await type("2", code: 19, in: window)
        XCTAssertEqual((window.firstResponder as? NSTextView)?.string, "2")
        XCTAssertTrue(answers.isEmpty)
    }

    /// A permission card can appear mid-typing, so no plain key may answer it.
    func testNoKeyAnswersAPermissionRequest() async throws {
        let window = try await asking(PendingRequest(id: "a", kind: .approval, title: "Run tests?", detail: "swift test", choices: ["once", "session", "deny"], sessionID: "live"))
        defer { window.close() }
        for (key, code) in [("1", 18), ("2", 19), ("y", 16), (" ", 49), ("\r", 36)] as [(String, UInt16)] { try await type(key, code: code, in: window) }
        XCTAssertTrue(answers.isEmpty, "\(answers)")
    }
}
