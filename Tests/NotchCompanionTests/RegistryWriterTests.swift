import XCTest
@testable import NotchCompanion

/// The registry on disk: one file per session, listed by `sessions.json`.
final class RegistryWriterTests: XCTestCase {
    private var root: URL!
    private var url: URL { root.appendingPathComponent("sessions.json") }
    private var folder: URL { RegistryWriter.folder(for: url) }
    private var files: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NotchCompanionTests.registry.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: root)
    }

    private func session(_ id: String, _ text: String = "Hello") -> CompanionSession {
        var session = CompanionSession(id: id, title: "Session \(id)")
        session.createdAt = Date(timeIntervalSince1970: 1_000)
        session.updatedAt = session.createdAt
        session.messages = [ChatMessage(id: id + "-m", role: "user", text: text, createdAt: Date(timeIntervalSince1970: 1_000))]
        return session
    }
    private func stored() throws -> [CompanionSession] { try XCTUnwrap(RegistryWriter.read(url)).sessions }
    private func permissions(_ path: String) throws -> Int { try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) }

    func testOnlyAChangedSessionGetsANewFile() throws {
        let writer = RegistryWriter(url: url)
        var sessions = ["a", "b", "c"].map { session($0) }
        try writer.write(sessions)
        let first = files, list = try Data(contentsOf: url)
        XCTAssertEqual(first.count, 3)
        try writer.write(sessions)
        XCTAssertEqual(files, first)
        XCTAssertEqual(try Data(contentsOf: url), list)
        sessions[1].messages[0].text = "Changed, with \"quotes\" and ünïcödé"
        try writer.write(sessions)
        XCTAssertEqual(files.intersection(first).count, 2, "The other two keep their files.")
        XCTAssertEqual(files.count, 3, "The replaced file is gone.")
        sessions.remove(at: 2)
        sessions.insert(session("new"), at: 0)
        try writer.write(sessions)
        XCTAssertEqual(try stored(), sessions, "Order, additions and removals are kept.")
        XCTAssertEqual(files.count, 3)
        XCTAssertEqual(try permissions(folder.path), 0o700)
        XCTAssertEqual(try permissions(url.path), 0o600)
        for file in files { XCTAssertEqual(try permissions(folder.appendingPathComponent(file).path), 0o600) }
        try writer.write([])
        XCTAssertEqual(try stored(), [])
        XCTAssertEqual(files, [])
    }

    /// The registry on disk is the last one asked for, also after a slower one.
    func testWritesKeepTheOrderTheyWereAskedIn() throws {
        let writer = RegistryWriter(url: url)
        let long = (0..<40).map { session("long-\($0)", String(repeating: "word ", count: 4_000)) }, short = [session("short")]
        for _ in 0..<3 {
            writer.writeLater(long) { _ in }
            try writer.write(short)
            XCTAssertEqual(try stored(), short)
            writer.writeLater(short) { _ in }
            try writer.write(long)
            XCTAssertEqual(try stored(), long)
        }
    }

    func testALoadedRegistryWritesOnlyWhatChangedSince() throws {
        var sessions = [session("a"), session("b")]
        try RegistryWriter(url: url).write(sessions)
        let first = files
        let writer = RegistryWriter(url: url)
        XCTAssertEqual(writer.load()?.sessions, sessions)
        sessions[0].draft = "Later"
        try writer.write(sessions)
        XCTAssertEqual(files.intersection(first).count, 1)
        XCTAssertEqual(try stored(), sessions)
    }

    /// The earlier single file is read, kept beside its replacement, and split at the first save.
    func testTheEarlierSingleFileIsSplitAndKept() throws {
        let sessions = [session("a"), session("b")]
        let legacy = try JSONEncoder().encode(sessions)
        try legacy.write(to: url)
        let writer = RegistryWriter(url: url)
        let loaded = try XCTUnwrap(writer.load())
        XCTAssertEqual(loaded.sessions, sessions)
        XCTAssertEqual(loaded.legacy, legacy)
        XCTAssertEqual(try Data(contentsOf: url), legacy, "Reading changes nothing.")
        try writer.write(sessions)
        XCTAssertEqual(try stored(), sessions)
        XCTAssertEqual(try Data(contentsOf: url.appendingPathExtension("before-split")), legacy)
        XCTAssertNil(try? JSONDecoder().decode([CompanionSession].self, from: Data(contentsOf: url)),
                     "An earlier build cannot read the list, so it leaves it alone.")
        // Back on an earlier build, whose file is then split again: neither backup replaces the other.
        let newer = try JSONEncoder().encode([session("c")])
        try newer.write(to: url)
        let again = RegistryWriter(url: url)
        XCTAssertEqual(again.load()?.sessions, [session("c")])
        try again.write([session("c")])
        let backups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains("before-split") }
        XCTAssertEqual(Set(try backups.map { try Data(contentsOf: $0) }), [legacy, newer])
    }

    /// A crash after the session files but before the list leaves the previous save whole.
    func testFilesNothingListsAreIgnoredAndClearedAfterADay() throws {
        let sessions = [session("a")]
        try RegistryWriter(url: url).write(sessions)
        let recent = folder.appendingPathComponent(UUID().uuidString + ".json"), old = folder.appendingPathComponent(UUID().uuidString + ".json")
        let foreign = folder.appendingPathComponent("notes.json")
        for file in [recent, old, foreign] { try JSONEncoder().encode(session("stray")).write(to: file) }
        for file in [old, foreign] { try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-90_000)], ofItemAtPath: file.path) }
        XCTAssertEqual(RegistryWriter(url: url).load()?.sessions, sessions)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path), "Another running copy may be about to list it.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path), "Only files this writer named are its own to remove.")
    }

    private var listed: [String] {
        get throws { try XCTUnwrap((JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])?["files"] as? [String]) }
    }

    /// A later layout, or a list with names this writer never gives, is refused before anything is read, saved or removed.
    func testALaterLayoutIsLeftAlone() throws {
        try RegistryWriter(url: url).write([session("a")])
        let file = try XCTUnwrap(files.first)
        let stray = folder.appendingPathComponent(UUID().uuidString + ".json")
        try Data("{}".utf8).write(to: stray)
        for path in [stray.path, folder.appendingPathComponent(file).path] {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-90_000)], ofItemAtPath: path)
        }
        let kept = files
        for index in [["version": 3, "files": [file]], ["version": 2, "files": [file, file]], ["version": 2, "files": ["../sessions.json"]],
                      ["version": 2, "files": ["notes.json"]]] as [[String: Any]] {
            let bytes = try JSONSerialization.data(withJSONObject: index)
            try bytes.write(to: url)
            let writer = RegistryWriter(url: url)
            XCTAssertNil(writer.load(), "\(index)")
            XCTAssertThrowsError(try writer.write([session("mine")]), "\(index)")
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(files, kept)
        }
    }

    private struct DiskFailure: Error {}

    /// Whichever step of a save fails, a fresh reader finds the whole save before or after it, the
    /// caller hears of it, and the next save goes through and leaves no file behind.
    func testAFailureAtAnyStepLeavesAWholeRegistry() throws {
        let before = [session("a"), session("b")], after = [session("a", "Changed"), session("b"), session("c")]
        for single in [false, true] {
            var step = 0, failed = true
            while failed {
                try? FileManager.default.removeItem(at: root)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                if single { try JSONEncoder().encode(before).write(to: url) } else { try RegistryWriter(url: url).write(before) }
                let old = files
                let writer = RegistryWriter(url: url)
                XCTAssertEqual(writer.load()?.sessions, before)
                var calls = 0
                writer.flush = { file in
                    defer { calls += 1 }
                    if calls == step { throw DiskFailure() }
                    try RegistryWriter.sync(file)
                }
                failed = false
                do { try writer.write(after) } catch is DiskFailure { failed = true }
                let found = try XCTUnwrap(RegistryWriter.read(url), "step \(step)")
                XCTAssertEqual(found.unreadable, [], "step \(step)")
                XCTAssertTrue(found.sessions == (failed ? before : after) || found.sessions == after, "step \(step)")
                if failed {
                    XCTAssertTrue(files.isSuperset(of: old), "The save before stays until this one is known to be on disk, step \(step)")
                    XCTAssertEqual(RegistryWriter(url: url).load()?.sessions, found.sessions)
                }
                writer.flush = RegistryWriter.sync
                try writer.write(after)
                XCTAssertEqual(try stored(), after)
                XCTAssertEqual(files, Set(try listed), "step \(step)")
                step += 1
            }
            XCTAssertGreaterThan(step, 4, "Every step was made to fail once.")
        }
    }

    /// A copy that gave up waiting for another one's save may have read half of each: it never saves that.
    @MainActor func testWhatWasReadDuringAnotherCopysSaveIsNeverSaved() throws {
        RegistryWriter.patience = 0.1
        defer { RegistryWriter.patience = 5 }
        try RegistryWriter(url: url).write([session("a"), session("b")])
        let first = RegistryWriter(url: url)
        _ = first.load()
        let after = [session("a", "Newer"), session("b")]
        let ready = DispatchSemaphore(value: 0), publish = DispatchSemaphore(value: 0), done = DispatchGroup()
        first.flush = { file in
            // The next list is written and about to replace the one on disk.
            if file.pathExtension == "new" { ready.signal(); publish.wait() }
            try RegistryWriter.sync(file)
        }
        DispatchQueue.global().async(group: done) { try? first.write(after) }
        ready.wait()
        let second = RegistryWriter(url: url)
        let view = try XCTUnwrap(second.load())
        XCTAssertNotNil(view.refusal)
        let suite = NSTemporaryDirectory() + "NotchCompanionTests.registry.\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let model = AppModel(storageURL: url, playsSounds: false, client: SilentTransport(), preferences: preferences)
        XCTAssertEqual(model.sessions.map(\.id), ["a", "b"], "It still shows them.")
        XCTAssertTrue(model.errorMessage?.hasPrefix("Another copy of Notch Companion") == true, model.errorMessage ?? "no message")
        publish.signal()
        done.wait()

        // The launch save, a later one and quitting all leave the other copy's save alone.
        XCTAssertThrowsError(try second.write([session("b")]))
        XCTAssertFalse(model.save())
        model.shutdown()
        XCTAssertEqual(try stored(), after)
        XCTAssertEqual(RegistryWriter.read(url)?.unreadable, [])
        XCTAssertEqual(files, Set(try listed))
        XCTAssertNil(RegistryWriter(url: url).load()?.refusal, "Reopened, it reads and saves again.")
    }

    /// Two running copies saving at the same moment: one waits for the other, so no list names a file the other removed.
    func testOverlappingSavesOfTwoCopiesNeverLoseAFile() throws {
        try RegistryWriter(url: url).write([session("a"), session("b")])
        let first = RegistryWriter(url: url), second = RegistryWriter(url: url)
        _ = first.load(); _ = second.load()
        let midway = DispatchSemaphore(value: 0), done = DispatchGroup()
        var order: [String] = []
        let lock = NSLock()
        var waited = false
        first.flush = { file in
            if !waited { waited = true; midway.signal(); Thread.sleep(forTimeInterval: 0.3) }
            try RegistryWriter.sync(file)
        }
        let mine = [session("a"), session("b", "Mine")], theirs = [session("a", "Theirs"), session("b")]
        DispatchQueue.global().async(group: done) { try? first.write(mine); lock.withLock { order.append("first") } }
        midway.wait()
        DispatchQueue.global().async(group: done) { try? second.write(theirs); lock.withLock { order.append("second") } }
        done.wait()
        XCTAssertEqual(order, ["first", "second"])
        XCTAssertEqual(try stored(), theirs)
        try first.write(mine)
        XCTAssertEqual(try stored(), mine, "It writes again what the other copy removed.")

        DispatchQueue.concurrentPerform(iterations: 2) { copy in
            for round in 0..<25 { try? (copy == 0 ? first : second).write([session("a", "\(copy) \(round)"), session("b"), session("c\(copy)")]) }
        }
        let found = try XCTUnwrap(RegistryWriter.read(url))
        XCTAssertEqual(found.unreadable, [])
        XCTAssertEqual(found.sessions.count, 3)
        XCTAssertEqual(files, Set(try listed), "Nothing is left behind either.")
    }

    func testOneUnreadableFileCostsOnlyItsSession() throws {
        try RegistryWriter(url: url).write([session("a")])
        let damaged = try XCTUnwrap(files.first)
        let writer = RegistryWriter(url: url)
        _ = writer.load()
        try writer.write([session("a"), session("b")])
        let bytes = Data("{ damaged".utf8)
        try bytes.write(to: folder.appendingPathComponent(damaged))
        let next = RegistryWriter(url: url)
        let loaded = try XCTUnwrap(next.load())
        XCTAssertEqual(loaded.sessions, [session("b")])
        XCTAssertEqual(loaded.unreadable, [damaged])
        try next.write([session("b"), session("c")])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(damaged)), bytes, "It stays untouched")
        XCTAssertEqual(RegistryWriter.read(url)?.unreadable, [damaged], "and listed.")
        for file in files { try bytes.write(to: folder.appendingPathComponent(file)) }
        XCTAssertNil(RegistryWriter(url: url).load(), "With nothing readable there is no registry to replace.")
    }

    /// Two running copies of the app: the last save wins, and it lists no file the other one replaced.
    func testASaveRestoresAFileAnotherCopyReplaced() throws {
        let first = RegistryWriter(url: url)
        try first.write([session("a"), session("b")])
        let second = RegistryWriter(url: url)
        _ = second.load()
        try second.write([session("a", "Theirs"), session("b")])
        try first.write([session("a"), session("b", "Mine")])
        XCTAssertEqual(try stored(), [session("a"), session("b", "Mine")])
        XCTAssertEqual(RegistryWriter.read(url)?.unreadable, [])
    }

    /// A failed save keeps the previous one, leaves nothing behind and succeeds once it can.
    func testAFailedSaveKeepsThePreviousOne() throws {
        let writer = RegistryWriter(url: url)
        try writer.write([session("a")])
        let before = files
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        XCTAssertThrowsError(try writer.write([session("a", "Changed")]))
        XCTAssertEqual(try stored(), [session("a")])
        XCTAssertEqual(files, before)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try writer.write([session("a", "Changed")])
        XCTAssertEqual(try stored(), [session("a", "Changed")])
    }

    @MainActor func testAppKeepsAnUnreadableRegistryAndReportsOneUnreadableSession() throws {
        let suite = NSTemporaryDirectory() + "NotchCompanionTests.registry.\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        try RegistryWriter(url: url).write([session("a"), session("b")])
        let damaged = try XCTUnwrap(files.first { (try? JSONDecoder().decode(CompanionSession.self, from: Data(contentsOf: folder.appendingPathComponent($0))))?.id == "a" })
        try Data("{".utf8).write(to: folder.appendingPathComponent(damaged))
        let model = AppModel(storageURL: url, playsSounds: false, client: SilentTransport(), preferences: preferences)
        XCTAssertEqual(model.sessions.map(\.id), ["b"])
        XCTAssertTrue(model.errorMessage?.hasPrefix("1 saved session could not be read.") == true, model.errorMessage ?? "no message")
        XCTAssertTrue(model.save())
        model.shutdown()
        XCTAssertEqual(RegistryWriter.read(url)?.unreadable, [damaged])
        for file in files { try Data("{".utf8).write(to: folder.appendingPathComponent(file)) }
        let list = try Data(contentsOf: url)
        let blocked = AppModel(storageURL: url, playsSounds: false, client: SilentTransport(), preferences: preferences)
        XCTAssertFalse(blocked.save())
        blocked.shutdown()
        XCTAssertEqual(try Data(contentsOf: url), list)
    }

    @MainActor private final class SilentTransport: RuntimeTransport {
        var onEvent: ((String, [String: Any]) -> Void)?
        var onConnectionChange: ((Bool, String?) -> Void)?
        func connect() async throws {}
        func disconnect() {}
        func request(_ method: String, params: [String: Any]) async throws -> [String: Any] { [:] }
    }
}
