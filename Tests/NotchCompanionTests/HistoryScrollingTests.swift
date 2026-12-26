import AppKit
import SwiftUI
import XCTest
@testable import NotchCompanion

final class HistoryScrollingTests: XCTestCase {
    /// Outlasts the coordinator's 35 ms follow however busy the Mac is: this timer is set on the
    /// same queue, after any follow already queued there has set its own, so it fires later.
    @MainActor private func settle() async {
        await withCheckedContinuation { done in
            DispatchQueue.main.async {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { done.resume() }
            }
        }
    }

    @MainActor private func installDriver(_ follow: HistoryScrollCoordinator, scroll: NSScrollView) {
        // The real view supplies ScrollViewProxy.scrollTo. This test driver
        // executes the same requested movement against an isolated native view.
        follow.installScrollAction {
            guard let document = scroll.documentView else { return }
            let clip = scroll.contentView
            let y = document.isFlipped ? max(0, document.bounds.maxY - clip.bounds.height) : document.bounds.minY
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
        }
        follow.attach(scroll)
    }

    /// AppKit announces every scroll of the user's right after the clip view moved.
    @MainActor private func userScrolls(_ scroll: NSScrollView, to y: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
    }

    @MainActor func testReadingEarlierMessagesDoesNotJumpOnNewActivity() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let document = FlippedHistoryDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        scroll.documentView = document
        let follow = HistoryScrollCoordinator()
        defer { follow.detach() }
        installDriver(follow, scroll: scroll)
        await settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, 800, accuracy: 1)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 400))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
        XCTAssertFalse(follow.followsLatest)
        document.setFrameSize(NSSize(width: 300, height: 1400))
        follow.contentChanged()
        await settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, 400, accuracy: 1)
        XCTAssertTrue(follow.hasNewActivity)
        follow.jumpToLatest()
        await settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, 1200, accuracy: 1)
        XCTAssertTrue(follow.followsLatest)
        XCTAssertFalse(follow.hasNewActivity)
    }

    @MainActor func testCurrentReaderFollowsAppendedOutput() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let document = FlippedHistoryDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 700))
        scroll.documentView = document
        let follow = HistoryScrollCoordinator()
        defer { follow.detach() }
        installDriver(follow, scroll: scroll)
        await settle()
        XCTAssertTrue(follow.followsLatest)
        document.setFrameSize(NSSize(width: 300, height: 1100))
        follow.contentChanged()
        await settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, 900, accuracy: 1)
        XCTAssertTrue(follow.followsLatest)
    }

    @MainActor func testInspectingCollapsedToolsSuspendsFollowing() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let document = FlippedHistoryDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 700))
        scroll.documentView = document
        let follow = HistoryScrollCoordinator()
        defer { follow.detach() }
        installDriver(follow, scroll: scroll)
        await settle()
        follow.stopFollowing()
        document.setFrameSize(NSSize(width: 300, height: 1500))
        await settle()
        XCTAssertFalse(follow.followsLatest)
        XCTAssertEqual(scroll.contentView.bounds.minY, 500, accuracy: 1)
        follow.resetForSession()
        await settle()
        XCTAssertTrue(follow.followsLatest)
        XCTAssertEqual(scroll.contentView.bounds.minY, 1300, accuracy: 1)
    }

    @MainActor func testToolGroupRelayoutCannotResumeFollowingOnItsOwn() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let document = FlippedHistoryDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        scroll.documentView = document
        let follow = HistoryScrollCoordinator()
        defer { follow.detach() }
        installDriver(follow, scroll: scroll)
        await settle()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 400))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
        XCTAssertFalse(follow.followsLatest)
        document.setFrameSize(NSSize(width: 300, height: 500))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
        XCTAssertFalse(follow.followsLatest)
        document.setFrameSize(NSSize(width: 300, height: 1200))
        follow.contentChanged()
        await settle()
        XCTAssertFalse(follow.followsLatest)
        XCTAssertTrue(follow.hasNewActivity)
    }

    @MainActor func testUserScrollCancelsFollowQueuedByLazyHistoryRemeasurement() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let document = FlippedHistoryDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        scroll.documentView = document
        let follow = HistoryScrollCoordinator()
        defer { follow.detach() }
        installDriver(follow, scroll: scroll)
        await settle()
        // Real LazyVStack history can grow its estimate in the same run-loop
        // pass as the reader moves upward. That must not snap back to the end.
        document.setFrameSize(NSSize(width: 300, height: 1400))
        userScrolls(scroll, to: 400)
        await settle()
        XCTAssertFalse(follow.followsLatest)
        XCTAssertEqual(scroll.contentView.bounds.minY, 400, accuracy: 1)
    }

    /// Measuring new rows and folding tool groups resize the document and move the clip view in one pass.
    @MainActor func testLayoutMovementKeepsFollowing() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let document = FlippedHistoryDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        scroll.documentView = document
        let follow = HistoryScrollCoordinator()
        defer { follow.detach() }
        installDriver(follow, scroll: scroll)
        await settle()
        for (height, y) in [(1400.0, 830.0), (1100, 700)] {
            document.setFrameSize(NSSize(width: 300, height: height))
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            await settle()
            XCTAssertTrue(follow.followsLatest)
            XCTAssertEqual(scroll.contentView.bounds.minY, height - 200, accuracy: 1)
        }
    }

    /// Streaming keeps a follow running nearly all the time; the user's scroll stops it regardless.
    @MainActor func testUserScrollStopsFollowingAtOnceDuringAFollow() async {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        scroll.documentView = FlippedHistoryDocument(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        let follow = HistoryScrollCoordinator()
        defer { follow.detach() }
        var scrolled = false
        follow.installScrollAction { [weak self] in
            guard !scrolled else { return }
            scrolled = true
            self?.userScrolls(scroll, to: 400)
            follow.contentChanged()
            XCTAssertTrue(follow.hasNewActivity, "Content right after the scroll no longer moves the view.")
        }
        follow.attach(scroll)
        await settle()
        XCTAssertTrue(scrolled)
        XCTAssertFalse(follow.followsLatest)
        XCTAssertEqual(scroll.contentView.bounds.minY, 400, accuracy: 1)
    }
}

private final class FlippedHistoryDocument: NSView {
    override var isFlipped: Bool { true }
}

private struct HistoryHost: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Group { if model.page == .session { ConversationHistoryView(model: model) } else { Color.clear } }
            .frame(width: 560, height: 420).background(Color.black)
    }
}

extension HistoryScrollingTests {
    /// Finished turns with many tool calls each: unfolded, every turn's work is taller than the view.
    fileprivate static func toolHeavySession(_ id: String) -> CompanionSession {
        var session = CompanionSession(id: id)
        let start = Date(timeIntervalSinceNow: -100_000)
        for turn in 0..<40 {
            let at = start.addingTimeInterval(Double(turn) * 600)
            session.messages.append(ChatMessage(id: "\(id)-u\(turn)", role: "user", text: "Question \(turn)", createdAt: at, turnID: "\(id)-u\(turn)"))
            for tool in 0..<25 {
                session.tools.append(ToolActivity(id: "\(id)-t\(turn)-\(tool)", name: "Bash", detail: "command \(tool)", state: .finished,
                                                  startedAt: at.addingTimeInterval(Double(tool)), finishedAt: at.addingTimeInterval(Double(tool) + 1), turnID: "\(id)-u\(turn)"))
            }
            session.messages.append(ChatMessage(id: "\(id)-a\(turn)", role: "assistant", text: String(repeating: "Answer \(turn) with several words of text. ", count: 30),
                                                createdAt: at.addingTimeInterval(60), turnID: "\(id)-u\(turn)"))
        }
        session.state = .finished
        return session
    }

    @MainActor private func host(_ model: AppModel) -> (NSHostingView<HistoryHost>, NSWindow) {
        let hosting = NSHostingView(rootView: HistoryHost(model: model))
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 560, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFront(nil)
        return (hosting, window)
    }

    @MainActor private func findScroll(_ view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.findScroll($0) }.first
    }

    /// The real transcript through a running turn: streamed text, arriving tool rows and folding groups.
    @MainActor func testRunningConversationStaysAtItsEndUntilTheUserScrolls() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(storageURL: folder.appendingPathComponent("sessions.json"), playsSounds: false)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: folder) }
        model.sessions = [TranscriptPerformanceTests.longSession(turns: 4)]
        model.currentID = "long"; model.page = .session
        let (hosting, window) = host(model)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let scroll = try XCTUnwrap(findScroll(hosting))
        func distance() -> CGFloat { (scroll.documentView?.bounds.maxY ?? 0) - scroll.contentView.bounds.maxY }
        func send(_ event: String, _ payload: [String: Any] = [:]) async throws {
            model.receive(event, payload: payload.merging(["session_id": "live"]) { own, _ in own })
            try await Task.sleep(for: .milliseconds(50))
        }
        func stream(_ text: String) async throws {
            for word in text.split(separator: " ") { try await send("message.delta", ["text": word + " "]) }
        }
        // The tail anchor rests above the transcript's bottom padding.
        func expectEnd(_ message: String) async throws {
            for _ in 0..<50 where distance() > 20 { try await Task.sleep(for: .milliseconds(40)) }
            XCTAssertLessThanOrEqual(distance(), 20, message)
        }
        model.sessions[0].messages.append(ChatMessage(id: "now", role: "user", text: "And now?", turnID: "now"))
        try await send("message.start")
        for step in 0..<3 {
            try await stream("Looking at the parser and its callers before changing the header row, because two of them read it twice.")
            for call in 0..<5 {
                try await send("tool.start", ["tool_id": "\(step)-\(call)", "name": "read_file", "context": "Part\(call).swift"])
                try await send("tool.complete", ["tool_id": "\(step)-\(call)", "result": "ok"])
            }
        }
        try await stream("The change touches three files and keeps the interface as it was.")
        try await expectEnd("A running turn stays at its end")

        // The scroll bar's accessibility value is a real scroll of the user's, through AppKit.
        try XCTUnwrap(scroll.verticalScroller).setAccessibilityValue(NSNumber(value: 0.3))
        XCTAssertGreaterThan(distance(), 100)
        try await stream("More of the answer arrives while the user reads further up.")
        XCTAssertGreaterThan(distance(), 100, "The user's place is kept")
    }

    @MainActor func testUnfoldedToolHeavyTranscriptShowsItsEndAfterLeavingAndReturning() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(storageURL: folder.appendingPathComponent("sessions.json"), playsSounds: false)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: folder) }
        var short = CompanionSession(id: "short")
        short.messages = [ChatMessage(role: "user", text: "Hi"), ChatMessage(role: "assistant", text: "Hello there")]
        short.state = .finished
        let long = Self.toolHeavySession("long")
        model.sessions = [long, short]
        model.expandedWork = Set(ConversationTimeline.build(session: long).compactMap { if case .work(let work) = $0 { work.id } else { nil } })
        model.currentID = "long"; model.page = .session
        let (hosting, window) = host(model)
        defer { window.close() }
        /// Rows are drawn (not the bare black panel) and the view rests at the transcript's end.
        func expectEnd(_ message: String) async throws {
            for _ in 0..<12 { hosting.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            var lit = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) where (bitmap.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.25 { lit += 1 }
            }
            XCTAssertGreaterThan(lit, 50, message)
            let scroll = try XCTUnwrap(findScroll(hosting))
            // The tail anchor sits above the transcript's bottom padding.
            XCTAssertEqual(scroll.contentView.bounds.maxY, scroll.documentView?.bounds.maxY ?? 0, accuracy: 20, message)
        }
        try await expectEnd("A long transcript opens at its end")
        model.page = .team
        try await Task.sleep(for: .milliseconds(100))
        model.page = .session
        try await expectEnd("Returning from another page shows the transcript")
        model.currentID = "short"
        try await Task.sleep(for: .milliseconds(200))
        model.currentID = "long"
        try await expectEnd("Returning from another session shows the transcript")
    }
}
