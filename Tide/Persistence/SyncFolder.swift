import CoreData
import Foundation
import TideKit

/// Keeps iPhone and Mac in step through any folder a cloud app shows in Files
/// or Finder (Proton Drive, Dropbox, …). Each device writes its own backup
/// file there; when another device's file is newer than the last one seen,
/// Tide asks before restoring or merging it. The database itself is never
/// put in the folder.
@MainActor
enum SyncFolder {
    private static let bookmarkKey = "sync.folder.bookmark"
    private static let nameKey = "sync.folder.name"
    private static let seenKey = "sync.seen"
    private static let lastWriteKey = "sync.lastWrite"
    private static let deviceKey = "sync.device"
    private static let prefix = "Tide Sync "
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
    }

    static func stop() {
        for key in [bookmarkKey, nameKey, seenKey, lastWriteKey] { defaults.removeObject(forKey: key) }
    }

    #if os(macOS)
    private static let bookmarkOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    private static let deviceLabel = "Mac"
    #else
    private static let bookmarkOptions: URL.BookmarkCreationOptions = []
    private static let resolveOptions: URL.BookmarkResolutionOptions = []
    private static let deviceLabel = "iPhone"
    #endif

    private static func withFolder<T>(_ body: (URL) throws -> T) -> T? {
        guard let data = defaults.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: resolveOptions, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if stale, let fresh = try? url.bookmarkData(options: bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: bookmarkKey)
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

    /// Writes this device's backup into the folder. Without `force` it waits
    /// until the last write is ten minutes old. Returns whether it wrote.
    @discardableResult
    static func write(context: NSManagedObjectContext, force: Bool) -> Bool {
        guard isOn else { return false }
        if !force, let last = lastWrite, Date.now.timeIntervalSince(last) < interval { return false }
        let wrote: Bool? = withFolder { folder in
            let data = try BackupService.makeBackup(context: context)
            try data.write(to: folder.appendingPathComponent(ownFileName), options: .atomic)
            return true
        }
        if wrote == true { defaults.set(Date.now.timeIntervalSince1970, forKey: lastWriteKey) }
        return wrote == true
    }

    // MARK: - Other devices' files

    /// The newest backup from another device that has not been offered yet
    /// (with `ignoringSeen`, the newest one regardless).
    static func newerBackup(ignoringSeen: Bool = false) -> RestoreRequest? {
        let seen = defaults.double(forKey: seenKey)
        let own = ownFileName
        let found: RestoreRequest?? = withFolder { folder in
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            var best: (date: Date, request: RestoreRequest)?
            for url in urls where url.pathExtension == BackupService.fileExtension
                && url.lastPathComponent.hasPrefix(prefix) && url.lastPathComponent != own {
                guard let data = try? Data(contentsOf: url), let root = try? BackupService.read(data),
                      let date = BackupService.summary(of: root).exportedAt else { continue }
                if !ignoringSeen, date.timeIntervalSince1970 <= seen { continue }
                if best == nil || date > best!.date {
                    let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: prefix, with: "")
                    best = (date, RestoreRequest(name: "From \(name)", root: root))
                }
            }
            return best?.request
        }
        guard let request = found ?? nil else { return nil }
        if let date = BackupService.summary(of: request.root).exportedAt {
            defaults.set(max(seen, date.timeIntervalSince1970), forKey: seenKey)
        }
        return request
    }
}
