import SwiftUI
import XCTest
@testable import NotchCompanion

@MainActor private final class IdleTransport: RuntimeTransport {
    var onEvent: ((String, [String: Any]) -> Void)?
    var onConnectionChange: ((Bool, String?) -> Void)?
    func connect() async throws {}
    func disconnect() {}
    var calls: [(String, [String: Any])] = []
    /// Accepts prompts, telling the test the moment one arrives.
    var onSubmit: (() -> Void)?
    func request(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        calls.append((method, params))
        if method == "prompt.submit", let onSubmit { onSubmit(); return [:] }
        guard method == "session.draft_title" else { throw AppError("Not connected.") }
        return ["title": "Tidy the readme"]
    }
}

/// Git runs only in temporary repositories, pushing to a local bare repository; `gh` is a fake script.
@MainActor final class GitActionsTests: XCTestCase {
    private var folders: [URL] = []
    private var models: [AppModel] = []
    private var suites: [String] = []

    override func tearDown() async throws {
        for model in models { model.shutdown() }
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        models = []; suites = []; folders = []
    }

    private func temporary(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notch-git-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        folders.append(url)
        return url
    }

    @discardableResult
    private func git(_ arguments: [String], at folder: URL) throws -> String {
        try WorkspaceChanges.run(arguments, at: folder.path, reportingErrors: true)
    }

    /// A repository on `branch` with one commit, its own identity and no hooks or signing, pushing to a bare `origin`.
    private func makeRepository(branch: String = "notch/fix-1a2b3c4d") throws -> (URL, URL) {
        let remote = temporary("remote"), repository = temporary("repo"), hooks = temporary("hooks")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main", remote.path], at: FileManager.default.temporaryDirectory)
        try git(["init", "-q", "-b", "main"], at: repository)
        for (key, value) in [("user.name", "Fixture"), ("user.email", "fixture@example.invalid"), ("commit.gpgsign", "false"), ("core.hooksPath", hooks.path)] {
            try git(["config", key, value], at: repository)
        }
        try Data("one\n".utf8).write(to: repository.appendingPathComponent("README.md"))
        try git(["add", "."], at: repository); try git(["commit", "-q", "-m", "Initial"], at: repository)
        try git(["remote", "add", "origin", remote.path], at: repository)
        try git(["push", "-q", "origin", "main"], at: repository)
        try git(["remote", "set-head", "origin", "main"], at: repository)
        if branch != "main" { try git(["checkout", "-q", "-b", branch], at: repository) }
        return (repository, remote)
    }

    func testParsesStatusIncludingRenamesUntrackedAndSpaces() {
        let files = GitActions.parseStatus(" M a.swift\0R  new name.txt\0old name.txt\0?? docs/new file.md\0 D gone.txt\0A  added.txt\0UU both.txt\0")
        XCTAssertEqual(files, [GitStatusFile(path: "a.swift", kind: "Modified"),
                               GitStatusFile(path: "new name.txt", oldPath: "old name.txt", kind: "Renamed"),
                               GitStatusFile(path: "docs/new file.md", kind: "Untracked"),
                               GitStatusFile(path: "gone.txt", kind: "Deleted"),
                               GitStatusFile(path: "added.txt", kind: "Added"),
                               GitStatusFile(path: "both.txt", kind: "Conflicted")])
    }

    func testRecognizesOnlyGitHubRemotes() {
        for url in ["https://github.com/owner/repo.git", "git@github.com:owner/repo.git", "ssh://git@github.com/owner/repo",
                    "https://user@github.com/owner/repo/", "https://GitHub.com/owner/repo"] {
            XCTAssertEqual(GitActions.githubRepository(url)?.lowercased(), "owner/repo", url)
        }
        for url in ["https://gitlab.com/owner/repo.git", "git@github.com.evil.com:owner/repo", "https://github.com/owner",
                    "https://github.com/owner/repo/extra", "/tmp/repo.git", "https://github.com/../x", nil] {
            XCTAssertNil(GitActions.githubRepository(url), url ?? "nil")
        }
    }

    func testConfirmsPushesOutsideTheSessionsOwnWorktreeBranch() {
        XCTAssertFalse(GitActions.needsPushConfirmation(branch: "notch/fix-1", defaultBranch: "main", worktreeBranch: "notch/fix-1"))
        XCTAssertTrue(GitActions.needsPushConfirmation(branch: "main", defaultBranch: "main", worktreeBranch: "main"))
        XCTAssertTrue(GitActions.needsPushConfirmation(branch: "master", defaultBranch: nil, worktreeBranch: nil))
        XCTAssertTrue(GitActions.needsPushConfirmation(branch: "trunk", defaultBranch: "trunk", worktreeBranch: "trunk"))
        XCTAssertTrue(GitActions.needsPushConfirmation(branch: "feature/x", defaultBranch: "main", worktreeBranch: nil))
        XCTAssertTrue(GitActions.needsPushConfirmation(branch: "notch/other", defaultBranch: "main", worktreeBranch: "notch/fix-1"))
    }

    func testCompareURLEncodesBranchesAndDraft() {
        let url = GitActions.compareURL(repository: "owner/repo", base: "main", head: "notch/fix #1", title: "Fix & test", body: "- a\n- b")
        XCTAssertEqual(url.absoluteString, "https://github.com/owner/repo/compare/main...notch/fix%20%231?expand=1&title=Fix%20%26%20test&body=-%20a%0A-%20b")
    }

    func testDraftMessageUsesTitleAndFiles() {
        XCTAssertEqual(GitActions.draftMessage(subject: "Fix the login form\nmore", files: [GitStatusFile(path: "a.swift", kind: "Modified")]),
                       "Fix the login form\n\n- Modified a.swift")
        XCTAssertEqual(GitActions.draftMessage(subject: " ", files: [GitStatusFile(path: "a", kind: "Added"), GitStatusFile(path: "b", kind: "Deleted")]),
                       "Update 2 files\n\n- Added a\n- Deleted b")
    }

    func testCommitsOnlyIncludedPathsThenPushesWithUpstream() throws {
        let (repository, remote) = try makeRepository()
        try Data("two\n".utf8).write(to: repository.appendingPathComponent("README.md"))
        try Data("new".utf8).write(to: repository.appendingPathComponent("*.txt"))
        try Data("keep".utf8).write(to: repository.appendingPathComponent("keep.txt"))
        try Data("staged".utf8).write(to: repository.appendingPathComponent("staged.txt"))
        try git(["add", "staged.txt"], at: repository)
        try git(["mv", "README.md", "Read me.md"], at: repository)

        var state = try XCTUnwrap(GitActions.read(repository.path))
        XCTAssertEqual(state.branch, "notch/fix-1a2b3c4d")
        XCTAssertEqual(state.remote, "origin")
        XCTAssertEqual(state.defaultBranch, "main")
        XCTAssertFalse(state.pushed)
        XCTAssertEqual(Set(state.files.map(\.path)), ["*.txt", "keep.txt", "staged.txt", "Read me.md"])
        let included = state.files.filter { $0.path == "*.txt" || $0.path == "Read me.md" }
        let hash = try GitActions.commit(included, message: "Add a file\n\nBody", at: state.root)
        XCTAssertFalse(hash.isEmpty)
        // Exactly the included paths (a literal `*`, the rename's both sides); the excluded staged file stays staged.
        XCTAssertEqual(try git(["show", "--name-status", "--format=%an %s", "HEAD"], at: repository),
                       "Fixture Add a file\n\nA\t*.txt\nD\tREADME.md\nA\tRead me.md\n")
        XCTAssertEqual(try git(["status", "--porcelain"], at: repository), "A  staged.txt\n?? keep.txt\n")

        try GitActions.push(remote: "origin", branch: "notch/fix-1a2b3c4d", at: state.root)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], at: repository), try git(["rev-parse", "notch/fix-1a2b3c4d"], at: remote))
        XCTAssertEqual(try git(["config", "branch.notch/fix-1a2b3c4d.remote"], at: repository), "origin\n")
        state = try XCTUnwrap(GitActions.read(repository.path))
        XCTAssertTrue(state.pushed)
        XCTAssertFalse(state.unpushed)
        XCTAssertEqual(state.subject, "Add a file")
        XCTAssertEqual(GitActions.draftBody(base: "main", remote: "origin", at: state.root), "- Add a file")
    }

    func testCommitsStagedAndUnstagedDeletions() throws {
        let (repository, _) = try makeRepository()
        try Data("b".utf8).write(to: repository.appendingPathComponent("b.txt"))
        try git(["add", "b.txt"], at: repository); try git(["commit", "-q", "-m", "Add b"], at: repository)
        try git(["rm", "-q", "README.md"], at: repository)
        try FileManager.default.removeItem(at: repository.appendingPathComponent("b.txt"))
        let state = try XCTUnwrap(GitActions.read(repository.path))
        XCTAssertEqual(state.files.map(\.kind), ["Deleted", "Deleted"])
        _ = try GitActions.commit(state.files, message: "Remove both", at: state.root)
        XCTAssertEqual(try git(["show", "--name-status", "--format=", "HEAD"], at: repository), "D\tREADME.md\nD\tb.txt\n")
        XCTAssertEqual(try git(["status", "--porcelain"], at: repository), "")
    }

    func testRefusesARecreatedRenameSourceLeftOut() throws {
        let (repository, _) = try makeRepository()
        try git(["mv", "README.md", "NEW.md"], at: repository)
        try Data("secret".utf8).write(to: repository.appendingPathComponent("README.md"))
        let state = try XCTUnwrap(GitActions.read(repository.path))
        let rename = try XCTUnwrap(state.files.first { $0.oldPath == "README.md" })
        XCTAssertThrowsError(try GitActions.commit([rename], message: "Rename", at: state.root)) {
            XCTAssertTrue($0.localizedDescription.contains("README.md was renamed and then recreated"), $0.localizedDescription)
        }
        XCTAssertEqual(try git(["rev-list", "--count", "HEAD"], at: repository), "1\n")
        _ = try GitActions.commit(state.files, message: "Rename and replace", at: state.root)
        XCTAssertEqual(try git(["show", "HEAD:README.md"], at: repository), "secret")
    }

    func testFailedHookShowsItsOutputAndCommitsNothing() throws {
        let (repository, _) = try makeRepository()
        let hooks = URL(fileURLWithPath: try git(["config", "core.hooksPath"], at: repository).trimmingCharacters(in: .newlines))
        let hook = hooks.appendingPathComponent("pre-commit")
        try Data("#!/bin/sh\necho 'lint failed: trailing space' >&2\nexit 1\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try Data("two\n".utf8).write(to: repository.appendingPathComponent("README.md"))
        let state = try XCTUnwrap(GitActions.read(repository.path))
        XCTAssertThrowsError(try GitActions.commit(state.files, message: "Change", at: state.root)) { error in
            XCTAssertTrue(error.localizedDescription.contains("lint failed: trailing space"), error.localizedDescription)
        }
        XCTAssertEqual(try git(["rev-list", "--count", "HEAD"], at: repository), "1\n")
        XCTAssertThrowsError(try GitActions.commit([], message: "Change", at: state.root)) { XCTAssertEqual($0.localizedDescription, "Nothing to commit.") }
    }

    func testPushWithoutRemoteShowsGitsError() throws {
        let (repository, _) = try makeRepository()
        try git(["remote", "remove", "origin"], at: repository)
        XCTAssertNil(GitActions.read(repository.path)?.remote)
        XCTAssertThrowsError(try GitActions.push(remote: "origin", branch: "notch/fix-1a2b3c4d", at: repository.path)) { error in
            XCTAssertTrue(error.localizedDescription.contains("origin"), error.localizedDescription)
        }
        XCTAssertNil(GitActions.read("/nonexistent-\(UUID())"))
    }

    /// A fake `gh` that logs its arguments, one per line, and answers like the real one.
    private func fakeGH(authenticated: Bool = true, output: String = "https://github.com/owner/repo/pull/7", fails: Bool = false) throws -> (URL, URL) {
        let folder = temporary("gh")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("log"), script = folder.appendingPathComponent("gh")
        try Data("""
        #!/bin/sh
        printf '%s\\n' "$@" >> '\(log.path)'
        if [ "$1" = auth ]; then exit \(authenticated ? 0 : 1); fi
        \(fails ? "echo '\(output)' >&2; exit 1" : "echo '\(output)'")
        """.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return (script, log)
    }

    func testPullRequestUsesGHLoginElseCompareURL() throws {
        let (repository, _) = try makeRepository()
        let (gh, log) = try fakeGH()
        let result = try GitActions.pullRequest(repository: "owner/repo", base: "main", head: "notch/fix-1a2b3c4d", title: "Fix; rm -rf $HOME",
                                                body: "Body `x`", at: repository.path, gh: gh)
        XCTAssertEqual(result, .created(URL(string: "https://github.com/owner/repo/pull/7")!))
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), """
        auth\nstatus\n--hostname\ngithub.com\npr\ncreate\n--repo\nowner/repo\n--base\nmain\n--head\nnotch/fix-1a2b3c4d\n--title\nFix; rm -rf $HOME\n--body\nBody `x`\n
        """)

        let (signedOut, _) = try fakeGH(authenticated: false)
        for gh in [signedOut, nil] {
            guard case .compare(let url) = try GitActions.pullRequest(repository: "owner/repo", base: "main", head: "b", title: "T", body: "", at: repository.path, gh: gh)
            else { return XCTFail("Expected the compare page") }
            XCTAssertTrue(url.absoluteString.hasPrefix("https://github.com/owner/repo/compare/main...b?"))
        }

        let (existing, _) = try fakeGH(output: "a pull request for branch \"b\" into branch \"main\" already exists:\nhttps://github.com/owner/repo/pull/3", fails: true)
        XCTAssertEqual(try GitActions.pullRequest(repository: "owner/repo", base: "main", head: "b", title: "T", body: "", at: repository.path, gh: existing),
                       .created(URL(string: "https://github.com/owner/repo/pull/3")!))
        let (failing, _) = try fakeGH(output: "GraphQL: No commits between main and b", fails: true)
        XCTAssertThrowsError(try GitActions.pullRequest(repository: "owner/repo", base: "main", head: "b", title: "T", body: "", at: repository.path, gh: failing)) {
            XCTAssertTrue($0.localizedDescription.contains("No commits between"), $0.localizedDescription)
        }
    }

    private func makeModel(session: CompanionSession) -> AppModel {
        let suite = NSTemporaryDirectory() + "notch-git-\(UUID().uuidString)"
        suites.append(suite)
        let model = AppModel(storageURL: temporary("store").appendingPathComponent("sessions.json"), playsSounds: false,
                             client: IdleTransport(), preferences: UserDefaults(suiteName: suite)!)
        models.append(model)
        model.sessions = [session]
        model.currentID = session.id
        return model
    }

    func testControllerWaitsForIdleThenCommitsPushesAndRecordsPullRequest() async throws {
        let (repository, remote) = try makeRepository()
        try git(["remote", "set-url", "origin", "https://github.com/owner/repo.git"], at: repository)
        try git(["remote", "set-url", "--push", "origin", remote.path], at: repository)
        try Data("two\n".utf8).write(to: repository.appendingPathComponent("README.md"))
        var session = CompanionSession(id: "s", title: "Fix the readme", state: .working, workspacePath: repository.path)
        session.worktree = SessionWorktree(repository: repository.path, project: repository.path, branch: "notch/fix-1a2b3c4d", path: repository.path, base: "main")
        let model = makeModel(session: session)
        let controller = model.gitActions(for: "s")
        XCTAssertTrue(controller === model.gitActions(for: "s"))
        await controller.refresh()
        XCTAssertEqual(controller.repository?.github, "owner/repo")
        await controller.writeMessage()
        XCTAssertEqual(controller.message, "Fix the readme\n\n- Modified README.md")

        // Busy: nothing happens.
        await controller.commit(thenPush: true)
        XCTAssertEqual(try git(["rev-list", "--count", "HEAD"], at: repository), "1\n")

        model.update("s") { $0.state = .finished }
        await controller.commit(thenPush: true)
        XCTAssertNil(controller.error)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], at: repository), try git(["rev-parse", "notch/fix-1a2b3c4d"], at: remote))
        XCTAssertEqual(controller.notice, "Pushed notch/fix-1a2b3c4d to origin.")
        XCTAssertTrue(controller.repository?.pushed == true)

        controller.toggle(.pullRequest)
        for _ in 0..<200 where controller.form != .pullRequest { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(controller.title, "Fix the readme")
        XCTAssertEqual(controller.base, "main")
        XCTAssertEqual(controller.body, "- Fix the readme")
        let (gh, _) = try fakeGH()
        controller.gh = { gh }
        await controller.createPullRequest()
        XCTAssertEqual(model.sessions[0].pullRequest, "https://github.com/owner/repo/pull/7")
        XCTAssertNil(controller.form)
    }

    /// The row is empty until the repository is read, so the open card has to start that read.
    func testMainFolderSessionReadsItsRepositoryAndShowsTheRow() async throws {
        _ = NSApplication.shared
        let (repository, _) = try makeRepository(branch: "main")
        let summary = TurnChanges(id: "turn", workspace: repository.path, files: [ChangedFile(path: "README.md")])
        var session = CompanionSession(id: "s", title: "Fix the readme", state: .finished,
                                       messages: [ChatMessage(id: "turn", role: "user", text: "Fix the readme.", turnID: "turn"),
                                                  ChatMessage(role: "assistant", text: "Done.", turnID: "turn")],
                                       workspacePath: repository.path)
        session.changes = [summary]
        let model = makeModel(session: session)
        model.reducedMotion = true
        let controller = model.gitActions(for: "s")
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 560, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ConversationHistoryView(model: model).frame(width: 560, height: 420))
        window.orderFront(nil)
        for _ in 0..<1000 where controller.repository == nil { try await Task.sleep(for: .milliseconds(20)) }
        window.close()
        XCTAssertEqual(controller.repository?.branch, "main")

        func cardHeight(row: Bool = true, isWorktree: Bool = false) -> CGFloat {
            let actions = row ? GitActionsView(controller: controller, isWorktree: isWorktree, harness: "Codex", openURL: { _ in }) : nil
            let card = ChangeSummaryView(summary: summary, editorName: "Editor", open: { _ in }, chooseEditor: { _ in }, onInspect: {},
                                         showsFiles: true, toggle: {}, actions: actions)
            return NSHostingView(rootView: card.frame(width: 480)).fittingSize.height
        }
        let bare = cardHeight(row: false)
        XCTAssertGreaterThan(cardHeight(), bare)
        controller.repository = nil
        XCTAssertEqual(cardHeight(), bare, "Outside Git there is no row and no gap for one")
        XCTAssertGreaterThan(cardHeight(isWorktree: true), bare, "A worktree session shows its row before the read")
    }

    func testMessagesArrivingDuringCommitAndPushWaitForBoth() async throws {
        let (repository, remote) = try makeRepository()
        try Data("two\n".utf8).write(to: repository.appendingPathComponent("README.md"))
        var session = CompanionSession(id: "s", runtimeID: "rt-s", title: "Fix the readme", state: .finished, workspacePath: repository.path)
        session.runtime = .codex
        session.worktree = SessionWorktree(repository: repository.path, project: repository.path, branch: "notch/fix-1a2b3c4d", path: repository.path, base: "main")
        session.queuedSends = [QueuedSend(id: "mine", text: "Next step", paused: true)]
        let model = makeModel(session: session)
        model.connection = true
        let transport = try XCTUnwrap(model.client as? IdleTransport)
        var pushedBeforeSend: Bool?
        transport.onSubmit = { [self] in
            guard pushedBeforeSend == nil else { return }
            pushedBeforeSend = (try? git(["rev-list", "--count", "notch/fix-1a2b3c4d"], at: remote)) == "2\n"
        }
        let controller = model.gitActions(for: "s")
        await controller.refresh()
        controller.message = "Two"
        XCTAssertTrue(model.gitActionsIdle("s"), "A paused message is not work")
        var done = false
        Task { await controller.commit(thenPush: true); done = true }
        while controller.working == nil, !done { await Task.yield() }
        model.resumeQueuedSends()
        model.update("s") { $0.queuedSends.append(QueuedSend(id: "watch", text: "CI failed", kind: ChatMessage.pullRequestWatch)) }
        // Any session's event looks for messages to send, at any point of the two.
        while !done { model.processDelegationWakes(); await Task.yield() }
        XCTAssertNil(controller.error)
        XCTAssertEqual(controller.notice, "Pushed notch/fix-1a2b3c4d to origin.")
        for _ in 0..<200 where pushedBeforeSend == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(pushedBeforeSend, true, "Nothing starts between Commit and Push")
        XCTAssertEqual(transport.calls.filter { $0.0 == "prompt.submit" }.compactMap { $0.1["text"] as? String }, ["Next step"])
        model.receive("message.complete", payload: ["session_id": "rt-s", "text": "Done."])
        for _ in 0..<200 where model.sessions[0].queuedSends.isEmpty == false { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(transport.calls.last { $0.0 == "prompt.submit" }?.1["text"] as? String, "CI failed")
        XCTAssertTrue(model.failedDeliveries.isEmpty)
    }

    func testClaudeDraftsTheSubjectOtherHarnessesFillIt() async throws {
        let (repository, _) = try makeRepository()
        try Data("two\n".utf8).write(to: repository.appendingPathComponent("README.md"))
        var session = CompanionSession(id: "s", runtimeID: "rt-s", title: "Fix the readme", state: .finished, workspacePath: repository.path)
        session.runtime = .claude
        let model = makeModel(session: session)
        let controller = model.gitActions(for: "s")
        await controller.refresh()
        XCTAssertTrue(controller.harnessDrafts)
        await controller.writeMessage()
        XCTAssertEqual(controller.message, "Tidy the readme\n\n- Modified README.md")
        let transport = try XCTUnwrap(model.client as? IdleTransport)
        XCTAssertEqual(transport.calls.map(\.0), ["session.draft_title"])
        XCTAssertEqual(transport.calls.first?.1["session_id"] as? String, "rt-s")
        model.update("s") { $0.runtime = .codex }
        controller.message = ""
        XCTAssertFalse(controller.harnessDrafts)
        await controller.writeMessage()
        XCTAssertEqual(controller.message, "Fix the readme\n\n- Modified README.md")
        XCTAssertEqual(transport.calls.count, 1)
    }

    func testPushToADefaultBranchAsksFirst() async throws {
        let (repository, remote) = try makeRepository(branch: "main")
        try Data("two\n".utf8).write(to: repository.appendingPathComponent("README.md"))
        try git(["commit", "-qam", "Two"], at: repository)
        let model = makeModel(session: CompanionSession(id: "s", title: "T", state: .finished, workspacePath: repository.path))
        let controller = model.gitActions(for: "s")
        await controller.push()
        XCTAssertEqual(controller.form, .confirmPush)
        XCTAssertNotEqual(try git(["rev-parse", "HEAD"], at: repository), try git(["rev-parse", "main"], at: remote))
        await controller.push(confirmed: true)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], at: repository), try git(["rev-parse", "main"], at: remote))
    }

    func testConfirmationCoversOnlyTheBranchItNamedAndAFailedPushRetries() async throws {
        let (repository, remote) = try makeRepository(branch: "feature/a")
        let model = makeModel(session: CompanionSession(id: "s", title: "T", state: .finished, workspacePath: repository.path))
        let controller = model.gitActions(for: "s")
        await controller.push()
        XCTAssertEqual(controller.form, .confirmPush)
        // The checkout moved to main before the user confirmed: ask again, push nothing.
        try git(["checkout", "-q", "main"], at: repository)
        await controller.push(confirmed: true)
        XCTAssertEqual(controller.form, .confirmPush)
        XCTAssertThrowsError(try git(["rev-parse", "--verify", "--quiet", "refs/heads/feature/a"], at: remote))
        try git(["checkout", "-q", "feature/a"], at: repository)
        await controller.push(confirmed: true)
        XCTAssertEqual(controller.form, .confirmPush, "The confirmation now names main")

        // A failed push shows Git's error; once the remote is back, Push works again.
        let url = try git(["remote", "get-url", "origin"], at: repository).trimmingCharacters(in: .newlines)
        try git(["remote", "set-url", "origin", url + "-missing"], at: repository)
        await controller.push()
        await controller.push(confirmed: true)
        XCTAssertNotNil(controller.error)
        try git(["remote", "set-url", "origin", url], at: repository)
        await controller.push()
        XCTAssertNil(controller.error)
        await controller.push(confirmed: true)
        XCTAssertNil(controller.error)
        XCTAssertEqual(try git(["rev-parse", "HEAD"], at: repository), try git(["rev-parse", "feature/a"], at: remote))
    }

    func testASendWaitsForAGitActionInProgress() async throws {
        let model = makeModel(session: CompanionSession(id: "s", title: "T", state: .finished))
        model.gitActions(for: "s").working = "Committing…"
        model.sessions[0].draft = "Next"
        let sent = await model.submit(reply: nil)
        XCTAssertFalse(sent)
        XCTAssertEqual(model.errorMessage, "Wait for the Git action to finish, then send.")
        XCTAssertEqual(model.sessions[0].draft, "Next")
    }

    func testSessionsSharingACheckoutWaitForEachOther() async throws {
        let folder = temporary("shared").path
        let model = makeModel(session: CompanionSession(id: "parent", title: "P", state: .finished, workspacePath: folder))
        var child = CompanionSession(id: "child", title: "C", state: .working, workspacePath: folder + "/app")
        child.parentSessionID = "parent"
        let elsewhere = CompanionSession(id: "other", title: "O", state: .working, workspacePath: folder + "-other")
        model.sessions += [child, elsewhere]
        // A busy session in the same checkout blocks Git actions; one in another folder does not.
        XCTAssertFalse(model.gitActionsIdle("parent"))
        model.update("child") { $0.state = .finished }
        XCTAssertTrue(model.gitActionsIdle("parent"))
        model.update("parent") { $0.state = .working }
        XCTAssertFalse(model.gitActionsIdle("child"), "A child's Git action waits for its parent in the shared folder")
        model.update("parent") { $0.state = .finished }
        // The parent's commit blocks a send from the child in the same checkout, not one elsewhere.
        model.gitActions(for: "parent").working = "Committing…"
        XCTAssertTrue(model.gitActionRunning(near: "child"))
        XCTAssertFalse(model.gitActionRunning(near: "other"))
        model.currentID = "child"
        model.sessions[1].draft = "Next"
        let sent = await model.submit(reply: nil)
        XCTAssertFalse(sent)
        XCTAssertEqual(model.errorMessage, "Wait for the Git action to finish, then send.")
    }

    func testCleanupKeepsAWorktreeDuringAGitAction() throws {
        var session = CompanionSession(id: "s", title: "T", state: .finished, workspacePath: "/w")
        session.isArchived = true
        session.worktree = SessionWorktree(repository: "/r", project: "/r", branch: "notch/x", path: "/w")
        let model = makeModel(session: session)
        model.currentID = nil
        XCTAssertTrue(model.worktreeCleanupDue(model.sessions[0]))
        model.gitActions(for: "s").working = "Pushing…"
        XCTAssertFalse(model.worktreeCleanupDue(model.sessions[0]))
        model.gitActions(for: "s").working = nil
        model.sessions[0].queuedSends = [QueuedSend(id: "q", text: "Later", paused: true)]
        XCTAssertFalse(model.worktreeCleanupDue(model.sessions[0]), "A queued message still needs it")
    }

    func testWorktreeRecordsItsBaseAndOldRecordsDecode() throws {
        let (repository, _) = try makeRepository(branch: "main")
        try git(["update-ref", "refs/remotes/origin/release/1", "main"], at: repository)
        let root = temporary("worktrees")
        for (base, expected) in [("main", "main"), ("origin/release/1", "release/1"), ("HEAD", "main")] {
            let (_, record) = try Delegation.makeWorktree(from: repository.path, name: "w", root: root, base: base)
            XCTAssertEqual(record.base, expected, base)
        }
        let old = try JSONDecoder().decode(SessionWorktree.self, from: Data(#"{"repository":"/r","project":"/r","branch":"notch/x","path":"/w"}"#.utf8))
        XCTAssertNil(old.base)
        let session = try JSONDecoder().decode(CompanionSession.self, from: Data(#"{"id":"s","runtime":"codex"}"#.utf8))
        XCTAssertNil(session.pullRequest)
    }
}
