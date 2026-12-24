import Darwin
import Foundation

/// The saved session registry: `sessions.json` lists one file per session, in order, in the
/// `Sessions` folder beside it, so a save writes only the sessions that changed. A changed
/// session goes to a new file, and one rename then publishes the new list, so the registry on
/// disk is always one whole save, also after a crash between two files. One serial queue keeps
/// the writes in the order they were asked for, so the debounced save can leave the main thread
/// and a save that must be on disk first still is; a lock file does the same for other running
/// copies of the app. A session equal to the one last saved keeps its file: text replaced by a
/// canonically equivalent form is saved as it was.
final class RegistryWriter: @unchecked Sendable {
    /// An object, so a build that expects the earlier array of sessions refuses it and leaves it alone.
    private struct Index: Codable {
        static let version = 2
        var version = Index.version
        var files: [String]

        init(files: [String]) { self.files = files }
        /// nil for the earlier array, told apart by its first byte since it can be large, for a
        /// later layout, and for names this writer never gives.
        init?(_ data: Data) {
            guard data.first == UInt8(ascii: "{"), let index = try? JSONDecoder().decode(Self.self, from: data),
                  index.version == Self.version, Set(index.files).count == index.files.count,
                  index.files.allSatisfy(RegistryWriter.isOwn) else { return nil }
            self = index
        }
    }

    struct Saved {
        var sessions: [CompanionSession]
        /// Files that could not be read. They stay listed and untouched.
        var unreadable: [String] = []
        /// The bytes of a registry from before sessions had their own files.
        var legacy: Data?
        /// Read while another running copy may have been saving, so it can be shown but never saved.
        var refusal: Error?
    }

    private let url: URL
    private var folder: URL { Self.folder(for: url) }
    private let queue = DispatchQueue(label: "NotchCompanion.registry", qos: .userInitiated)
    /// Each session as last saved, and its file. Only touched on `queue`, like the rest.
    private var saved: [String: (session: CompanionSession, file: String)] = [:]
    private var unreadable: [String] = []
    /// Why this copy may not save: what it read may mix two saves of another one.
    private var refusal: Error?
    /// How long to wait for another copy's save.
    nonisolated(unsafe) static var patience: TimeInterval = 5
    /// A list was published but may not survive a power loss yet; until it does, the files it replaced stay.
    private var unsettled = false
    private var replaced: Set<String> = []
    /// Puts a file, or a folder's entries, on disk. Tests make it fail or wait.
    var flush: (URL) throws -> Void = RegistryWriter.sync

    init(url: URL) { self.url = url }

    static func folder(for url: URL) -> URL { url.deletingLastPathComponent().appendingPathComponent("Sessions", isDirectory: true) }

    /// nil without a registry, or when none of it can be read.
    static func read(_ url: URL) -> Saved? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let index = Index(data) else { return legacy(data) }
        return read(index, in: folder(for: url)).map { Saved(sessions: $0.compactMap(\.session), unreadable: $0.filter { $0.session == nil }.map(\.file)) }
    }

    private static func legacy(_ data: Data) -> Saved? {
        (try? JSONDecoder().decode([CompanionSession].self, from: data)).map { Saved(sessions: $0, legacy: data) }
    }

    private static func read(_ index: Index, in folder: URL) -> [(file: String, session: CompanionSession?)]? {
        var sessions = [CompanionSession?](repeating: nil, count: index.files.count)
        sessions.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: slots.count) { position in
                slots[position] = try? JSONDecoder().decode(CompanionSession.self, from: Data(contentsOf: folder.appendingPathComponent(index.files[position])))
            }
        }
        return index.files.isEmpty || sessions.contains { $0 != nil } ? Array(zip(index.files, sessions)).map { (file: $0, session: $1) } : nil
    }

    /// Reads the registry and remembers what is on disk, so the next save writes only what differs.
    func load() -> Saved? {
        queue.sync {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let lock: Lock
            do { lock = try Lock(url) } catch {
                refusal = error
                var view = Self.read(url)
                view?.refusal = error
                return view
            }
            defer { lock.release() }
            guard let data = try? Data(contentsOf: url) else { return nil }
            guard let index = Index(data) else { return Self.legacy(data) }
            guard let rows = Self.read(index, in: folder) else { return nil }
            for row in rows { if let session = row.session { saved[session.id] = (session, row.file) } else { unreadable.append(row.file) } }
            if unreadable.isEmpty { removeStrays(notIn: Set(index.files)) }
            return Saved(sessions: rows.compactMap(\.session), unreadable: unreadable)
        }
    }

    /// Returns once these sessions, and every write asked for before them, are on disk.
    func write(_ sessions: [CompanionSession]) throws {
        try queue.sync { try store(sessions) }
    }

    /// Writes off the calling thread; a failure is reported on the main queue.
    func writeLater(_ sessions: [CompanionSession], failed: @escaping @MainActor (Error) -> Void) {
        queue.async {
            do { try self.store(sessions) } catch { DispatchQueue.main.async { MainActor.assumeIsolated { failed(error) } } }
        }
    }

    private func store(_ sessions: [CompanionSession]) throws {
        if let refusal { throw refusal }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = try Lock(url)
        defer { lock.release() }
        // Another running copy may have saved since, so the disk says what this save replaces.
        let current = try published()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var kept: [String: (session: CompanionSession, file: String)] = [:]
        var written: [String] = []
        do {
            var list = try sessions.map { session in
                // That copy may also have removed the file this one still remembers.
                if let entry = saved[session.id], entry.session == session, files.fileExists(atPath: folder.appendingPathComponent(entry.file).path) {
                    kept[session.id] = entry
                    return entry.file
                }
                let file = UUID().uuidString + ".json"
                written.append(file)
                try put(try encoder.encode(session), at: folder.appendingPathComponent(file))
                kept[session.id] = (session, file)
                return file
            }
            list += unreadable
            if list != current.files {
                if current.legacy { try keepLegacy() }
                if !written.isEmpty { try flush(folder) }
                try publish(encoder.encode(Index(files: list)))
                unsettled = true
                replaced.formUnion(current.files ?? [])
            }
            replaced.subtract(list)
            saved = kept
        } catch {
            // Nothing lists them yet, and a full disk must not also fill up with them.
            for file in written { try? files.removeItem(at: folder.appendingPathComponent(file)) }
            throw error
        }
        // From here the new list is the registry: a failure is reported and tried again by the
        // next save, and both saves' files stay until the list is known to be on disk.
        if unsettled {
            try flush(url.deletingLastPathComponent())
            unsettled = false
            for file in replaced { try? files.removeItem(at: folder.appendingPathComponent(file)) }
            replaced = []
        }
    }

    /// The list on disk now. A registry this build cannot read is never replaced.
    private func published() throws -> (files: [String]?, legacy: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (nil, false) }
        let data = try Data(contentsOf: url)
        if let index = Index(data) { return (index.files, false) }
        guard data.first == UInt8(ascii: "[") else {
            throw AppError("The saved session history is from another version of Notch Companion. It was left untouched.")
        }
        return (nil, true)
    }

    /// The rename is the last step that can fail, so either list is whole and its files exist.
    private func publish(_ list: Data) throws {
        let next = url.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: next)
        do {
            try put(list, at: next)
            guard rename(next.path, url.path) == 0 else { throw Self.posixError() }
        } catch {
            try? FileManager.default.removeItem(at: next)
            throw error
        }
    }

    private func put(_ data: Data, at file: URL) throws {
        try data.write(to: file, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try flush(file)
    }

    static func sync(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw posixError() }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else { throw posixError() }
    }

    private static func posixError() -> Error { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    /// The single-file registry stays beside its replacement, for going back to an earlier build:
    /// the first one, and the latest when an earlier build has written another since.
    private func keepLegacy() throws {
        let first = url.appendingPathExtension("before-split")
        guard FileManager.default.fileExists(atPath: first.path) else { return try FileManager.default.copyItem(at: url, to: first) }
        let copy = url.appendingPathExtension("before-split-latest.new")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: url, to: copy)
        guard rename(copy.path, url.appendingPathExtension("before-split-latest").path) == 0 else { throw Self.posixError() }
    }

    /// The names this writer gives session files.
    private static func isOwn(_ file: String) -> Bool {
        file.hasSuffix(".json") && UUID(uuidString: String(file.dropLast(5)))?.uuidString == String(file.dropLast(5))
    }

    /// Files a crash left before they were listed.
    private func removeStrays(notIn listed: Set<String>) {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in contents where Self.isOwn(file.lastPathComponent) && !listed.contains(file.lastPathComponent) {
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date < Date().addingTimeInterval(-86_400) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Held while one copy of the app reads or saves. The system releases it when its process ends.
    private struct Lock {
        private let descriptor: Int32

        init(_ registry: URL) throws {
            descriptor = open(registry.appendingPathExtension("lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw RegistryWriter.posixError() }
            let deadline = Date().addingTimeInterval(RegistryWriter.patience)
            while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
                guard errno == EWOULDBLOCK || errno == EINTR, Date() < deadline else {
                    close(descriptor)
                    throw AppError("Another copy of Notch Companion is using the session history. Quit one of them, then reopen this one.")
                }
                usleep(5_000)
            }
        }

        func release() { close(descriptor) }
    }
}
