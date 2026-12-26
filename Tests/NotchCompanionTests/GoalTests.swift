import XCTest
@testable import NotchCompanion

@MainActor private final class GoalTransport: RuntimeTransport {
    var onEvent: ((String, [String: Any]) -> Void)?
    var onConnectionChange: ((Bool, String?) -> Void)?
    var calls: [(String, [String: Any])] = []
    var refuse = false
    /// Ends the turn before `prompt.submit` returns, as a result frame can.
    var completeBeforeAck: String?
    /// Holds `prompt.submit`'s setup until released.
    var holdAttach: CheckedContinuation<Void, Never>?
    var holding = false

    func connect() async throws { onConnectionChange?(true, nil) }
    func disconnect() {}
    func request(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        calls.append((method, params))
        if method == "prompt.submit", refuse { throw CodexClientError.rpc(-32600, "Refused") }
        if method == "session.permission.set", holding { await withCheckedContinuation { holdAttach = $0 } }
        if method == "prompt.submit", let answer = completeBeforeAck {
            completeBeforeAck = nil
            onEvent?("message.start", ["session_id": "live", "role": "assistant"])
            onEvent?("message.complete", ["session_id": "live", "text": answer, "status": "complete"])
        }
        return [:]
    }
    var prompts: [String] { calls.filter { $0.0 == "prompt.submit" }.compactMap { $0.1["text"] as? String } }
}

@MainActor final class GoalTests: XCTestCase {
    private var folder: URL!
    private var transport: GoalTransport!
    private var model: AppModel!
    private var preferences: UserDefaults!
    private var suite: String!
    private var storage: URL { folder.appendingPathComponent("sessions.json") }
    private var id: String { model.currentID! }
    private var goal: SessionGoal? { model.current?.goal }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("goals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        transport = GoalTransport()
        suite = NSTemporaryDirectory() + "goals-\(UUID().uuidString)"
        preferences = UserDefaults(suiteName: suite)!
        model = AppModel(storageURL: storage, playsSounds: false, client: transport, preferences: preferences)
        await model.connect()
        model.sessions[0].runtime = .codex
        model.sessions[0].profileID = RuntimeRoute.defaultProfile(.codex)
        model.sessions[0].runtimeID = "live"
        model.sessions[0].storedID = "stored"
        model.sessions[0].state = .finished
        model.sessions[0].workspacePath = folder.path
        model.sessions[0].trustedProjectPath = folder.path
        model.sessions[0].nativeSubmissionAttempted = true
    }
    override func tearDown() async throws {
        model.shutdown()
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 where !predicate() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(predicate())
    }
    /// Waits for the next prompt, then ends its turn with `answer`.
    private func endTurn(_ answer: String, status: String = "complete", after count: Int, extra: [String: Any] = [:]) async throws {
        try await wait { transport.prompts.count == count && model.current?.isBusy == true }
        model.receive("message.start", payload: ["session_id": "live", "role": "assistant"])
        model.receive("message.complete", payload: ["session_id": "live", "text": answer, "status": status].merging(extra) { $1 })
    }
    private func settle() async throws { try await Task.sleep(for: .milliseconds(80)) }

    func testTheMarkerCountsOnlyAsTheLastPlainLine() {
        XCTAssertEqual(SessionGoal.completion("All tests pass.\n\nGOAL COMPLETE"), "All tests pass.")
        XCTAssertEqual(SessionGoal.completion("Did it.\nGOAL COMPLETE  \n\n"), "Did it.")
        XCTAssertEqual(SessionGoal.completion("GOAL COMPLETE"), "")
        XCTAssertEqual(SessionGoal.completion("````\ncode\n`````\n\nDone.\nGOAL COMPLETE"), "Done.", "A longer fence of the same kind closes it")
        XCTAssertEqual(SessionGoal.completion("Intro\n\nShipped the fix\nand the test.\nGOAL COMPLETE"), "Intro\n\nShipped the fix\nand the test.".components(separatedBy: "\n\n").last)
        for answer in ["GOAL COMPLETE\n\nBut one test still fails.",
                       "Reply with GOAL COMPLETE on its own last line when it is fully done.",
                       "> GOAL COMPLETE",
                       "```\nGOAL COMPLETE\n```",
                       "```text\nGOAL COMPLETE",
                       "    GOAL COMPLETE",
                       "**GOAL COMPLETE**",
                       "`GOAL COMPLETE`",
                       "GOAL COMPLETE.",
                       "````\n```\nGOAL COMPLETE",
                       "~~~\n```\nGOAL COMPLETE",
                       "```\n``` swift\nGOAL COMPLETE",
                       "```\n    ```\nGOAL COMPLETE",
                       "GOAL COMPLET",
                       "goal complete",
                       ""] {
            XCTAssertNil(SessionGoal.completion(answer), answer)
        }
    }

    func testAGoalContinuesUntilTheAgentReportsItComplete() async throws {
        model.startGoal(id, objective: "All tests pass", cap: 10)
        XCTAssertEqual(goal?.turns, 1)
        try await endTurn("Fixed two tests; one left.", after: 1)
        let first = try XCTUnwrap(model.current?.messages.first { $0.role == "user" })
        XCTAssertEqual(first.kind, ChatMessage.goal)
        XCTAssertEqual(first.agentLabel, "Goal")
        XCTAssertTrue(transport.prompts[0].hasPrefix("Goal: All tests pass"))
        XCTAssertTrue(transport.prompts[0].contains("GOAL COMPLETE"))

        // One follow-up, through the queue and labelled.
        try await endTurn("Fixed the last one.\n\nGOAL COMPLETE", after: 2)
        XCTAssertTrue(transport.prompts[1].hasPrefix("Continue working toward the goal: All tests pass"))
        XCTAssertEqual(model.current?.messages.filter { $0.kind == ChatMessage.goal }.count, 2)
        XCTAssertNil(goal, "Reached: the goal ends")
        let reached = try XCTUnwrap(model.current?.messages.last)
        XCTAssertEqual(reached.kind, ChatMessage.goalReached)
        XCTAssertTrue(reached.isSessionMarker)
        XCTAssertEqual(reached.text, "Fixed the last one.")
        // The transcript shows the goal and the answers; what the agent is told stays out of it and in the saved history.
        XCTAssertEqual(shown(try XCTUnwrap(model.current)), ["All tests pass", "Fixed two tests; one left.", "Continuing toward the goal", "Fixed the last one.", "Goal reached"])
        XCTAssertEqual(model.current?.messages.last { $0.role == "assistant" }?.text, "Fixed the last one.\n\nGOAL COMPLETE")
        XCTAssertEqual(SessionDigest.answer(try XCTUnwrap(model.current)), "Fixed the last one.")
        try await settle()
        XCTAssertEqual(transport.prompts.count, 2, "Nothing more is sent")
        XCTAssertTrue(model.current?.queuedSends.isEmpty == true)
    }

    func testTheCapPausesAndContinueAllowsAnotherCap() async throws {
        model.startGoal(id, objective: "Ship it", cap: 2)
        try await endTurn("Working.", after: 1)
        XCTAssertEqual(model.current?.goalFooter, nil, "Not while idle")
        try await wait { model.current?.isBusy == true }
        XCTAssertEqual(model.current?.goalFooter, "Goal · turn 2 of 2")
        try await endTurn("Still working.", after: 2)
        try await settle()
        XCTAssertEqual(transport.prompts.count, 2)
        XCTAssertEqual(goal?.pause, .cap)
        XCTAssertEqual(goal?.pauseText, "Goal paused after 2 turns")
        XCTAssertEqual(goal?.pauseReason, "Paused after 2 turns")
        model.resumeGoal(id)
        XCTAssertEqual(goal?.limit, 4)
        try await endTurn("More.", after: 3)
        XCTAssertEqual(goal.map { [$0.turns, $0.limit] }, [4, 4])
    }

    /// Every message row of the transcript, folded or not.
    private func shown(_ session: CompanionSession) -> [String] {
        func texts(_ item: ConversationTimelineItem) -> [String] {
            switch item {
            case .message(let message), .commentary(let message): return [message.text]
            case .work(let work): return work.entries.flatMap(texts)
            default: return []
            }
        }
        return ConversationTimeline.build(session: session).flatMap(texts)
    }

    private func session(_ rows: [(role: String, text: String, kind: String?)]) -> CompanionSession {
        var session = CompanionSession(id: "goal", title: "Work")
        session.messages = rows.enumerated().map { index, row in
            ChatMessage(id: "m\(index)", role: row.role, text: row.text, createdAt: Date(timeIntervalSince1970: Double(index)), kind: row.kind)
        }
        return session
    }

    func testOnlyTheAnswerThatCompletedAGoalLosesItsMarker() {
        let goal = SessionGoal(objective: "Goal: two parts\n\nWork toward this goal across turns.\n\nThen ship", cap: 3, limit: 3)
        for answer in ["GOAL COMPLETE", "Status:\nGOAL COMPLETE", "I will write GOAL COMPLETE at the end."] {
            XCTAssertEqual(shown(session([("user", goal.startText, nil), ("assistant", answer, nil)])), [goal.startText, answer], "No goal was set here")
        }
        // The same words from an earlier answer, before the goal, stay too.
        let code = "    let ready = true\n\nEverything passes.  \n\nGOAL COMPLETE\n"
        XCTAssertEqual(shown(session([
            ("user", "Say it", nil), ("assistant", "Status:\nGOAL COMPLETE", nil),
            ("user", goal.startText, ChatMessage.goal), ("assistant", code, nil), ("system", "Everything passes.", ChatMessage.goalReached),
            ("user", "Again", nil), ("assistant", "GOAL COMPLETE", nil)])),
            ["Say it", "Status:\nGOAL COMPLETE", goal.objective, "    let ready = true\n\nEverything passes.", "Goal reached", "Again", "GOAL COMPLETE"])
        // An answer that is only the marker leaves just Goal reached.
        XCTAssertEqual(shown(session([("user", goal.startText, ChatMessage.goal), ("assistant", "GOAL COMPLETE", nil), ("system", "", ChatMessage.goalReached)])),
                       [goal.objective, "Goal reached"])
    }

    func testFindAndSessionSearchSeeOnlyWhatTheTranscriptShows() {
        let goal = SessionGoal(objective: "Every snapshot test passes", cap: 3, limit: 3)
        let session = session([("user", goal.startText, ChatMessage.goal), ("assistant", "One left.", nil), ("user", goal.continueText, ChatMessage.goal),
                               ("assistant", "Repaired it.\n\nGOAL COMPLETE", nil), ("system", "Repaired it.", ChatMessage.goalReached)])
        func found(_ query: String) -> [String] { TranscriptFind.matches(query, in: ConversationTimeline.build(session: session)).map(\.id) }
        XCTAssertEqual(found("snapshot test"), ["message:m0"], "Not again at the follow-up")
        XCTAssertEqual(found("Repaired"), ["message:m3"])
        XCTAssertTrue(session.matches("snapshot test") && session.matches("repaired it"))
        for hidden in ["Work toward this goal across turns", "GOAL COMPLETE", "Reply with"] {
            XCTAssertEqual(found(hidden), [], hidden)
            XCTAssertFalse(session.matches(hidden), hidden)
        }
    }

    func testStopFailureAndDisconnectPauseWithoutAFollowUp() async throws {
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await wait { transport.prompts.count == 1 && model.current?.isBusy == true }
        await model.interrupt()
        model.receive("message.complete", payload: ["session_id": "live", "text": "", "status": "interrupted"])
        try await settle()
        XCTAssertEqual(goal?.pause, .stopped)
        XCTAssertEqual(transport.prompts.count, 1)

        model.resumeGoal(id)
        try await endTurn("", status: "error", after: 2)
        try await settle()
        XCTAssertEqual(goal?.pause, .failed)
        XCTAssertEqual(transport.prompts.count, 2)

        model.resumeGoal(id)
        try await wait { transport.prompts.count == 3 && model.current?.isBusy == true }
        model.receive("runtime.connection", payload: ["route": model.current!.route.eventKey, "connected": false])
        XCTAssertEqual(goal?.pause, .interrupted)
        XCTAssertEqual(goal?.turns, 3)
    }

    func testAPauseOrClearStopsTheNextTurnAndARefusedSendIsNotRetried() async throws {
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await wait { transport.prompts.count == 1 && model.current?.isBusy == true }
        model.pauseGoal(id)
        model.receive("message.start", payload: ["session_id": "live", "role": "assistant"])
        model.receive("message.complete", payload: ["session_id": "live", "text": "Done part.", "status": "complete"])
        try await settle()
        XCTAssertEqual(goal?.pause, .user)
        XCTAssertEqual(transport.prompts.count, 1)

        transport.refuse = true
        model.resumeGoal(id)
        try await wait { model.current?.goal?.pause == .failed }
        XCTAssertEqual(goal?.turns, 1, "The refused message is not counted")
        XCTAssertTrue(model.current?.queuedSends.isEmpty == true)
        model.clearGoal(id)
        XCTAssertNil(goal)
    }

    func testAQuestionOrABusyChildWaitsAndTheUsersOwnTurnContinues() async throws {
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await wait { transport.prompts.count == 1 && model.current?.isBusy == true }
        model.receive("message.start", payload: ["session_id": "live", "role": "assistant"])
        model.receive("message.questions", payload: ["session_id": "live", "questions": [["title": "Which branch?", "options": []]]])
        model.receive("message.complete", payload: ["session_id": "live", "text": "Which branch?", "status": "complete"])
        try await settle()
        XCTAssertEqual(transport.prompts.count, 1, "An open question waits for the user")
        XCTAssertNil(goal?.pause)

        // The user's reply is their own turn; its end continues the goal.
        await model.submit(reply: "main")
        try await endTurn("Using main.", after: 2)
        try await wait { transport.prompts.count == 3 }
        XCTAssertTrue(transport.prompts[2].hasPrefix("Continue working toward the goal"))
        XCTAssertEqual(goal?.turns, 2, "The user's own turn is not counted")

        // A child still working keeps the session busy: no follow-up until its wake's turn ends.
        model.sessions[0].agents = [ChildAgent(id: "child", title: "Child", state: .working)]
        model.receive("message.start", payload: ["session_id": "live", "role": "assistant"])
        model.receive("message.complete", payload: ["session_id": "live", "text": "Waiting on the child.", "status": "complete"])
        try await settle()
        XCTAssertEqual(transport.prompts.count, 3)
        XCTAssertTrue(model.current?.queuedSends.isEmpty == true)
    }

    func testALimitPausesAndResumeAtResetCountsTowardTheGoal() async throws {
        model.startGoal(id, objective: "Ship it", cap: 10)
        model.receive("runtime.rateLimits", payload: ["runtime": "codex",
            "limits": [RuntimeRateLimit(name: "5-hour", usedPercent: 100, resetsAt: Date().addingTimeInterval(3_600), reached: true)]])
        try await endTurn("", status: "error", after: 1, extra: ["limit_reached": true])
        XCTAssertEqual(goal?.pause, .limit)
        let turn = try XCTUnwrap(model.current?.latestUserRowID)
        model.resumeAtReset(id, turn: turn)
        let entry = try XCTUnwrap(model.current?.queuedSends.first)
        model.sendResumeNow(entry.id)
        try await endTurn("Resumed and progressed.", after: 2)
        XCTAssertEqual(goal?.turns, 3, "The resumed turn counts, then the goal continues")
        try await wait { transport.prompts.count == 3 }
        XCTAssertNil(goal?.pause)
    }

    func testAGoalNeverSendsAtLaunchAndShowsAsPaused() async throws {
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await endTurn("Progress.", after: 1)
        // A follow-up waiting at quit (the session still busy elsewhere) is dropped uncounted.
        model.sessions[0].queuedSends = [QueuedSend(id: "goal-next", text: "Continue", kind: ChatMessage.goal)]
        model.sessions[0].goal?.turns = 2
        XCTAssertTrue(model.save())
        model.shutdown()
        let reopened = AppModel(storageURL: storage, playsSounds: false, client: transport, preferences: preferences)
        defer { reopened.shutdown() }
        let session = try XCTUnwrap(reopened.sessions.first)
        XCTAssertEqual(session.goal?.pause, .quit)
        XCTAssertEqual(session.goal?.turns, 1)
        XCTAssertTrue(session.queuedSends.isEmpty)
        XCTAssertFalse(reopened.hasActiveWork)
    }

    func testGoalsAreOnlyForTopLevelSessionsAndOlderRegistriesDecode() throws {
        XCTAssertTrue(model.offersGoal(model.sessions[0]))
        var child = model.sessions[0]
        child.parentSessionID = "parent"
        XCTAssertFalse(model.offersGoal(child))
        child.forkedFrom = ForkRecord(sourceSessionID: "parent", sourceTitle: "Parent", sourceStoredID: "p", userMessageIDs: [], nativeMessageID: nil, latest: true)
        XCTAssertTrue(child.isSideChat)
        XCTAssertFalse(model.offersGoal(child), "Not for side chats")
        child.forkedFrom = nil
        child.parentSessionID = nil
        child.isLegacyPrivate = true
        XCTAssertFalse(model.offersGoal(child))

        let old = #"[{"id":"s","runtime":"codex"}]"#
        XCTAssertNil(try JSONDecoder().decode([CompanionSession].self, from: Data(old.utf8)).first?.goal)
        let future = #"[{"id":"s","runtime":"codex","title":"Kept","goal":{"objective":"x","cap":1,"limit":1,"pause":"someday"}}]"#
        let session = try XCTUnwrap(JSONDecoder().decode([CompanionSession].self, from: Data(future.utf8)).first)
        XCTAssertNil(session.goal, "An unreadable goal is dropped, not the conversation")
        XCTAssertEqual(session.title, "Kept")
    }

    func testATurnEndingBeforeItsSendIsAcknowledgedStillContinues() async throws {
        transport.completeBeforeAck = "First part done."
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await wait { transport.prompts.count == 2 }
        XCTAssertEqual(goal?.turns, 2)
        try await wait { model.current?.queuedSends.isEmpty == true }
    }

    func testStopDuringSetupKeepsTheGoalMessageUnsent() async throws {
        model.sessions[0].permissionMode = .plan
        model.permissionOverrides.insert(id)
        transport.holding = true
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await wait { transport.holdAttach != nil }
        model.pauseGoal(id)
        transport.holding = false
        transport.holdAttach?.resume()
        try await wait { model.current?.queuedSends.isEmpty == true && !model.isSubmitting(id) }
        XCTAssertTrue(transport.prompts.isEmpty, "Paused before its send intent: never sent")
        XCTAssertEqual(goal?.pause, .user)
        XCTAssertEqual(goal?.turns, 0)
    }

    func testANativeChildFinishingAfterItsParentContinuesTheGoal() async throws {
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await wait { transport.prompts.count == 1 && model.current?.isBusy == true }
        model.receive("subagent.start", payload: ["session_id": "live", "subagent_id": "child", "name": "Helper"])
        model.receive("message.start", payload: ["session_id": "live", "role": "assistant"])
        model.receive("message.complete", payload: ["session_id": "live", "text": "Waiting on the helper.", "status": "complete"])
        try await settle()
        XCTAssertEqual(transport.prompts.count, 1)
        model.receive("subagent.complete", payload: ["session_id": "live", "subagent_id": "child", "status": "complete"])
        try await wait { transport.prompts.count == 2 }
    }

    func testRepeatedLimitsCountResumedTurnsAndKeepToTheCap() async throws {
        model.resumeAutomatically = true
        model.startGoal(id, objective: "Ship it", cap: 2)
        let reset = Date().addingTimeInterval(3_600)
        model.receive("runtime.rateLimits", payload: ["runtime": "codex",
            "limits": [RuntimeRateLimit(name: "5-hour", usedPercent: 100, resetsAt: reset, reached: true)]])
        try await endTurn("", status: "error", after: 1, extra: ["limit_reached": true])
        let entry = try XCTUnwrap(model.current?.queuedSends.first { $0.resumesTurnID != nil })
        model.sendResumeNow(entry.id)
        try await endTurn("", status: "error", after: 2, extra: ["limit_reached": true])
        XCTAssertEqual(goal?.turns, 2, "The resumed turn counts though it failed")
        XCTAssertEqual(goal?.pause, .limit)
        XCTAssertNil(model.current?.queuedSends.first { $0.resumesTurnID != nil }, "No resume past the cap")
    }

    func testALimitPausedGoalWaitsForResumeAfterLaunch() async throws {
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await endTurn("", status: "error", after: 1, extra: ["limit_reached": true])
        XCTAssertEqual(goal?.pause, .limit)
        XCTAssertTrue(model.save())
        model.shutdown()
        let reopened = AppModel(storageURL: storage, playsSounds: false, client: transport, preferences: preferences)
        defer { reopened.shutdown() }
        XCTAssertEqual(reopened.sessions.first?.goal?.pause, .quit)
    }

    func testAOneTurnGoalStartedDuringAnotherTurnStillSends() async throws {
        await model.submit(reply: "Look around first")
        try await wait { transport.prompts.count == 1 && model.current?.isBusy == true }
        model.startGoal(id, objective: "Ship it", cap: 1)
        model.editGoal(id, objective: "Ship it today", cap: 1)
        model.receive("message.start", payload: ["session_id": "live", "role": "assistant"])
        model.receive("message.complete", payload: ["session_id": "live", "text": "Looked.", "status": "complete"])
        try await wait { transport.prompts.count == 2 }
        XCTAssertTrue(transport.prompts[1].hasPrefix("Goal: Ship it today"), "An unsent goal message states the edited definition")
        XCTAssertNil(goal?.pause)
    }

    func testClearingDuringSetupThenStartingAgainLeavesTheNewGoalAlone() async throws {
        model.sessions[0].permissionMode = .plan
        transport.holding = true
        model.startGoal(id, objective: "Old", cap: 10)
        try await wait { transport.holdAttach != nil }
        model.clearGoal(id)
        transport.holding = false
        model.startGoal(id, objective: "New", cap: 10)
        transport.holdAttach?.resume()
        try await wait { transport.prompts.count == 1 }
        XCTAssertTrue(transport.prompts[0].hasPrefix("Goal: New"))
        XCTAssertNil(goal?.pause)
    }

    func testAnAppOwnedChildFinishingAfterItsParentContinuesTheGoalUnannounced() async throws {
        var posted: [SystemNotice] = []
        model.postSystemNotice = { posted.append($0) }
        var chat = CompanionSession(id: "chat", runtimeID: "chat", title: "Side chat", workspacePath: folder.path)
        chat.runtime = .codex
        chat.parentSessionID = id
        chat.forkedFrom = ForkRecord(sourceSessionID: id, sourceTitle: "T", sourceStoredID: "stored", userMessageIDs: ["u"], latest: true)
        model.sessions.append(chat)
        model.sessions[0].agents = [ChildAgent(id: "side-chat:chat", title: "Side chat", state: .idle, turnID: "side-chat:chat", sessionID: "chat")]
        // The goal turn ends while the side chat works, then the side chat's own turn ends.
        func endTurnBeforeChat(_ answer: String, after count: Int, chat status: String = "complete") async throws {
            try await wait { transport.prompts.count == count && model.current?.isBusy == true }
            model.receive("message.start", payload: ["session_id": "chat", "role": "assistant"])
            try await endTurn(answer, after: count)
            XCTAssertEqual(model.current?.isBusy, true)
            model.receive("message.complete", payload: ["session_id": "chat", "text": "Answer.", "status": status])
        }
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await endTurnBeforeChat("First step.", after: 1)
        // One the user stopped settles the turn the same way.
        try await endTurnBeforeChat("Second step.", after: 2, chat: "interrupted")
        try await wait { transport.prompts.count == 3 }
        XCTAssertEqual(goal?.turns, 3)
        XCTAssertTrue(posted.isEmpty, "A turn whose follow-up is queued is not announced")
        try await endTurnBeforeChat("Shipped.\n\nGOAL COMPLETE", after: 3)
        try await settle()
        XCTAssertNil(goal)
        XCTAssertEqual(transport.prompts.count, 3)
        XCTAssertEqual(posted.map(\.sessionID), [id], "Announced once")
    }

    func testAGoalMessageDuringAGitActionWaitsForIt() async throws {
        model.gitActions(for: id).working = "Pushing…"
        model.startGoal(id, objective: "Ship it", cap: 10)
        try await settle()
        XCTAssertTrue(transport.prompts.isEmpty)
        XCTAssertNil(goal?.pause)
        model.gitActions(for: id).working = nil
        try await wait { transport.prompts.count == 1 }
        XCTAssertEqual(goal?.turns, 1)
    }
}
