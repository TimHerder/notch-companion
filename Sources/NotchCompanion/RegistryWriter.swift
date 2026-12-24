import Foundation

/// The saved session registry: `sessions.json` lists one file per session, in order, in the
/// `Sessions` folder beside it, so a save writes only the sessions that changed. A changed
/// session goes to a new file and the list is replaced atomically, so the registry on disk is
/// always one whole save, also after a crash between two files. One serial queue keeps the
/// writes in the order they were asked for, so the debounced save can leave the main thread
/// and a save that must be on disk first still is. A session equal to the one last saved
/// keeps its file: text replaced by a canonically equivalent form is saved as it was.
final class RegistryWriter: @unchecked Sendable {
    /// An object, so a build that expects the earlier array of sessions refuses it and leaves it alone.
    private struct Index: Codable {
        var version = 2
        var files: [String]

        init(files: [String]) { self.files = files }
        /// nil for the earlier array, told apart by its first byte: it can be large.
        init?(_ data: Data) {
            guard data.first == UInt8(ascii: "{"), let index = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
            self = index
        }
    }

    struct Saved {
        var sessions: [CompanionSession]
        /// Files that could not be read. They stay listed and untouched.
        var unreadable: [String] = []
        /// The bytes of a registry from before sessions had their own files.
        var legacy: Data?
    }

    private let url: URL
    private var folder: URL { Self.folder(for: url) }
    private let queue = DispatchQueue(label: "NotchCompanion.registry", qos: .userInitiated)
    /// Each session as last saved, and its file. Only touched on `queue`, like the rest.
    private var saved: [String: (session: CompanionSession, file: String)] = [:]
    /// What the list on disk names; nil before the first save, and while it is the earlier single file.
    private var listed: [String]?
    private var unreadable: [String] = []
    private var replacesLegacy = false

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
            guard let data = try? Data(contentsOf: url) else { return nil }
            guard let index = Index(data) else {
                let legacy = Self.legacy(data)
                replacesLegacy = legacy != nil
                return legacy
            }
            guard let rows = Self.read(index, in: folder) else { return nil }
            for row in rows { if let session = row.session { saved[session.id] = (session, row.file) } else { unreadable.append(row.file) } }
            listed = index.files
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
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var kept: [String: (session: CompanionSession, file: String)] = [:]
        var written: [String] = []
        do {
            var list = try sessions.map { session in
                // Another running copy of the app may have replaced the file this one still lists.
                if let entry = saved[session.id], entry.session == session, files.fileExists(atPath: folder.appendingPathComponent(entry.file).path) {
                    kept[session.id] = entry
                    return entry.file
                }
                let file = UUID().uuidString + ".json"
                written.append(file)
                try encoder.encode(session).write(to: folder.appendingPathComponent(file), options: .withoutOverwriting)
                try settle(folder.appendingPathComponent(file))
                kept[session.id] = (session, file)
                return file
            }
            list += unreadable
            if list != listed {
                if replacesLegacy { try keepLegacy() }
                try encoder.encode(Index(files: list)).write(to: url, options: .atomic)
                // On disk before the files it no longer lists go.
                try settle(url)
                for file in Set(listed ?? []).subtracting(list) { try? files.removeItem(at: folder.appendingPathComponent(file)) }
                listed = list
            }
            saved = kept
        } catch {
            // A full disk must not also fill up with files nothing lists.
            for file in written { try? files.removeItem(at: folder.appendingPathComponent(file)) }
            throw error
        }
    }

    private func settle(_ file: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    /// The single-file registry stays beside its replacement, for going back to an earlier build.
    private func keepLegacy() throws {
        var backup = url.appendingPathExtension("before-split")
        if FileManager.default.fileExists(atPath: backup.path) { backup = url.appendingPathExtension("before-split-\(Int(Date().timeIntervalSince1970))") }
        try FileManager.default.copyItem(at: url, to: backup)
        replacesLegacy = false
    }

    /// Files a crash left before they were listed. A day's grace spares another running copy's save.
    private func removeStrays(notIn listed: Set<String>) {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in contents where file.pathExtension == "json" && !listed.contains(file.lastPathComponent) {
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date < Date().addingTimeInterval(-86_400) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
