import IOKit.pwr_mgt
import XCTest
@testable import NotchCompanion

@MainActor final class KeepAwakeTests: XCTestCase {
    private final class SilentTransport: RuntimeTransport {
        var onEvent: ((String, [String: Any]) -> Void)?
        var onConnectionChange: ((Bool, String?) -> Void)?
        func connect() async throws {}
        func disconnect() {}
        func request(_ method: String, params: [String: Any]) async throws -> [String: Any] { [:] }
    }
    private var folder: URL!
    private var suite = ""
    private var preferences: UserDefaults!
    private var model: AppModel!

    override func setUp() async throws {
        suite = "NotchCompanionTests.awake.\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        preferences = UserDefaults(suiteName: suite)!
        model = make()
    }
    override func tearDown() async throws {
        model.shutdown()
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    private func make() -> AppModel {
        AppModel(storageURL: folder.appendingPathComponent("sessions.json"), playsSounds: false, client: SilentTransport(), preferences: preferences)
    }
    /// What macOS itself lists for this process, as `pmset -g assertions` does.
    private var held: Bool {
        var list: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess, let all = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return (all[NSNumber(value: getpid())] ?? []).contains { ($0[kIOPMAssertionNameKey] as? String)?.contains("Notch Companion") == true }
    }

    func testTheMacStaysAwakeWhileAnAgentWorksAndAMinuteAfter() {
        let start = Date()
        model.sessions = [CompanionSession(id: "a", state: .working, updatedAt: start)]
        model.updateKeepAwake(now: start)
        XCTAssertTrue(held)
        model.sessions[0].state = .finished
        model.updateKeepAwake(now: start.addingTimeInterval(59))
        XCTAssertTrue(held, "A queued turn or a wake may follow.")
        model.updateKeepAwake(now: start.addingTimeInterval(60))
        XCTAssertFalse(held)
        model.updateKeepAwake(now: start.addingTimeInterval(120))
        XCTAssertFalse(held)
    }

    func testWaitingIdleAndSilentWorkLetTheMacSleep() {
        let now = Date()
        for (session, awake) in [(CompanionSession(state: .waiting, updatedAt: now), false),
                                 (CompanionSession(state: .finished, updatedAt: now), false),
                                 (CompanionSession(state: .working, updatedAt: now.addingTimeInterval(-3_601)), false),
                                 (CompanionSession(nativeActivityUnverified: "Unknown", state: .working, updatedAt: now), false),
                                 (CompanionSession(state: .waiting, agents: [ChildAgent(id: "c", title: "Child", state: .waiting)], updatedAt: now), false),
                                 (CompanionSession(state: .finished, agents: [ChildAgent(id: "c", title: "Child")], updatedAt: now), true)] {
            XCTAssertEqual(session.needsMacAwake(now: now), awake)
        }
    }

    /// The session shows its waiting child first, which must not hide the one still working.
    func testAWaitingChildDoesNotHideAWorkingOne() {
        model.sessions = [CompanionSession(id: "p", runtimeID: "parent", state: .working)]
        model.receive("message.start", payload: ["session_id": "parent"])
        model.receive("subagent.start", payload: ["session_id": "parent", "subagent_id": "working"])
        model.receive("subagent.start", payload: ["session_id": "parent", "subagent_id": "waiting", "status": "waiting"])
        model.receive("message.complete", payload: ["session_id": "parent", "text": "Delegated"])
        XCTAssertEqual(model.sessions[0].displayState, .waiting)
        let start = Date()
        for second in stride(from: 0.0, through: 200, by: 40) {
            model.updateKeepAwake(now: start.addingTimeInterval(second))
            XCTAssertTrue(held, "\(second) s")
        }
        model.receive("subagent.complete", payload: ["session_id": "parent", "subagent_id": "working"])
        XCTAssertEqual(model.sessions[0].displayState, .waiting)
        model.updateKeepAwake(now: start.addingTimeInterval(259))
        XCTAssertTrue(held)
        model.updateKeepAwake(now: start.addingTimeInterval(260))
        XCTAssertFalse(held, "Only the child waiting for you is left.")
    }

    func testTheSwitchTakesEffectAtOnceAndIsKept() {
        XCTAssertTrue(model.keepAwake)
        model.sessions = [CompanionSession(id: "a", state: .working)]
        model.updateKeepAwake()
        XCTAssertTrue(held)
        model.keepAwake = false
        XCTAssertFalse(held)
        model.updateKeepAwake()
        XCTAssertFalse(held)
        XCTAssertFalse(make().keepAwake)
        model.keepAwake = true
        XCTAssertTrue(held)
        model.shutdown()
        XCTAssertFalse(held, "Quitting lets go.")
    }
}
