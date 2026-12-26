import CoreData
import CryptoKit
import Foundation
import TideKit

/// Keeps iPhone and Mac in step through any folder a cloud app shows in Files
/// or Finder (Proton Drive, Dropbox, …). Each device writes its own backup
/// file there; when another device's file is newer than the last one seen,
/// Tide asks before restoring or merging it. The database itself is never
/// put in the folder.
@MainActor
enum SyncFolder {
    private static let bookmarkKey = SettingsKey.folderBookmark
    private static let nameKey = SettingsKey.folderName
    private static let seenKey = SettingsKey.folderSeen
    private static let lastWriteKey = SettingsKey.folderLastWrite
    private static let deviceKey = SettingsKey.deviceID
    private static let writtenKey = SettingsKey.folderWritten
    private nonisolated static let prefix = "Tide Sync "
    /// Between automatic writes when the app comes to the front.
    private static let interval: TimeInterval = 600

    private static var defaults: UserDefaults { .standard }

    static var isOn: Bool { defaults.data(forKey: bookmarkKey) != nil }
    static var folderName: String? { defaults.string(forKey: nameKey) }

    static var lastWrite: Date? {
        let value = defaults.double(forKey: lastWriteKey)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    // MARK: - Folder

    /// Remembers the folder the user picked.
    static func choose(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        defaults.set(try url.bookmarkData(options: bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil), forKey: bookmarkKey)
        defaults.set(url.lastPathComponent, forKey: nameKey)
        defaults.removeObject(forKey: seenKey)
        defaults.removeObject(forKey: lastWriteKey)
        defaults.removeObject(forKey: writtenKey)
        stampWritten = nil
    }

    static func stop() {
        for key in [bookmarkKey, nameKey, seenKey, lastWriteKey, writtenKey] { defaults.removeObject(forKey: key) }
        stampWritten = nil
    }

    #if os(macOS)
    private nonisolated static let bookmarkOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private nonisolated static let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    private static let deviceLabel = "Mac"
    #else
    private nonisolated static let bookmarkOptions: URL.BookmarkCreationOptions = []
    private nonisolated static let resolveOptions: URL.BookmarkResolutionOptions = []
    private static let deviceLabel = "iPhone"
    #endif

    private static func withFolder<T>(_ body: (URL) throws -> T) -> T? {
        withFolder(defaults.data(forKey: bookmarkKey), body)
    }

    private nonisolated static func withFolder<T>(_ bookmark: Data?, _ body: (URL) throws -> T) -> T? {
        guard let data = bookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: resolveOptions, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if stale, let fresh = try? url.bookmarkData(options: bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: SettingsKey.folderBookmark)
        }
        return try? body(url)
    }

    // MARK: - This device's file

    private static var deviceID: String {
        if let id = defaults.string(forKey: deviceKey) { return id }
        let id = String(UUID().uuidString.prefix(4))
        defaults.set(id, forKey: deviceKey)
        return id
    }

    private static var ownFileName: String { "\(prefix)\(deviceLabel) \(deviceID).\(BackupService.fileExtension)" }

    /// What a backup holds, apart from when and by which version it was made.
    nonisolated static func fingerprint(_ root: [String: Any]) -> String? {
        guard let objects = root["objects"] as? [String: [[String: Any]]] else { return nil }
        let ordered = objects.mapValues { records in
            records.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ordered, options: [.sortedKeys]) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Writes this device's backup into the folder. Without `force` it waits
    /// until the last write is ten minutes old. Unchanged data isn't written
    /// again, so the other device isn't asked about it. Returns whether it wrote.
    /// The work happens off the main thread.
    @discardableResult
    static func write(context: NSManagedObjectContext, force: Bool) async -> Bool {
        guard isOn else { return false }
        if !force, let last = lastWrite, Date.now.timeIntervalSince(last) < interval { return false }
        let stamp = DataStamp.value
        // Nothing was edited since this launch's last write.
        if stamp == stampWritten, withFolder({ FileManager.default.fileExists(atPath: $0.appendingPathComponent(ownFileName).path) }) == true {
            return false
        }
        guard let data = try? await BackupService.makeBackupInBackground(context: context) else { return false }
        let bookmark = defaults.data(forKey: bookmarkKey)
        let name = ownFileName
        let previous = defaults.string(forKey: writtenKey)
        let result = await Task.detached(priority: .utility) { () -> WriteResult in
            let done: WriteResult? = withFolder(bookmark) { folder in
                let file = folder.appendingPathComponent(name)
                let print = fingerprint(try BackupService.read(data))
                if print != nil, print == previous, FileManager.default.fileExists(atPath: file.path) {
                    return .unchanged
                }
                try data.write(to: file, options: .atomic)
                return .wrote(print)
            }
            return done ?? .failed
        }.value
        // The folder was changed or removed meanwhile.
        guard defaults.data(forKey: bookmarkKey) != nil else { return false }
        switch result {
        case .failed:
            return false
        case .unchanged:
            stampWritten = stamp
            return false
        case .wrote(let print):
            stampWritten = stamp
            defaults.set(Date.now.timeIntervalSince1970, forKey: lastWriteKey)
            defaults.set(print, forKey: writtenKey)
            return true
        }
    }

    /// The same, finished before returning: for quitting on the Mac.
    static func writeBeforeQuitting(context: NSManagedObjectContext) {
        guard isOn, DataStamp.value != stampWritten, let data = try? BackupService.makeBackup(context: context) else { return }
        let wrote: Bool? = withFolder { folder in
            let file = folder.appendingPathComponent(ownFileName)
            let print = fingerprint(try BackupService.read(data))
            if print != nil, print == defaults.string(forKey: writtenKey), FileManager.default.fileExists(atPath: file.path) {
                return false
            }
            try data.write(to: file, options: .atomic)
            defaults.set(print, forKey: writtenKey)
            return true
        }
        if wrote == true { defaults.set(Date.now.timeIntervalSince1970, forKey: lastWriteKey) }
    }

    private static var stampWritten: Int?

    private enum WriteResult: Sendable {
        case failed, unchanged
        case wrote(String?)
    }

    // MARK: - Other devices' files

    /// The newest backup from another device that you haven't answered yet
    /// (with `ignoringSeen`, the newest one regardless). One that holds the
    /// same as this device isn't worth asking about.
    static func newerBackup(context: NSManagedObjectContext, ignoringSeen: Bool = false) async -> RestoreRequest? {
        guard let bookmark = defaults.data(forKey: bookmarkKey) else { return nil }
        let seen = defaults.double(forKey: seenKey)
        let own = ownFileName
        let found = await Task.detached(priority: .utility) { () -> Found in
            let request: RestoreRequest?? = withFolder(bookmark) { folder in
                let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                var best: (date: Date, request: RestoreRequest)?
                for url in urls where url.pathExtension == "tide"
                    && url.lastPathComponent.hasPrefix(prefix) && url.lastPathComponent != own {
                    guard let data = try? Data(contentsOf: url), let root = try? BackupService.read(data),
                          let date = BackupService.summary(of: root).exportedAt else { continue }
                    if !ignoringSeen, date.timeIntervalSince1970 <= seen { continue }
                    if best == nil || date > best!.date {
                        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: prefix, with: "")
                        best = (date, RestoreRequest(name: "From \(name)", root: root, syncDate: date))
                    }
                }
                return best?.request
            }
            return Found(request: request ?? nil)
        }.value
        guard let request = found.request else { return nil }
        if let mine = try? await BackupService.makeBackupInBackground(context: context), let root = try? BackupService.read(mine),
           fingerprint(root) == fingerprint(request.root) {
            markAnswered(request)
            return nil
        }
        return request
    }

    private struct Found: @unchecked Sendable {
        var request: RestoreRequest?
    }

    /// You restored, merged or declined it: don't ask about it again.
    static func markAnswered(_ request: RestoreRequest) {
        guard let date = request.syncDate else { return }
        defaults.set(max(defaults.double(forKey: seenKey), date.timeIntervalSince1970), forKey: seenKey)
    }
}
