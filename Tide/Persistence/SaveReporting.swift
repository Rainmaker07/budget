import CoreData
import Foundation
import OSLog

extension NSNotification.Name {
    /// A save failed; the object is the message to show.
    static let tideSaveFailed = NSNotification.Name("tide.saveFailed")
}

extension NSManagedObjectContext {
    /// Saves, and says so on screen if that fails, instead of losing the
    /// change silently. The changes stay in memory, so a later save retries.
    @discardableResult
    func saveReporting() -> Bool {
        do {
            try save()
            return true
        } catch {
            NotificationCenter.default.post(name: .tideSaveFailed,
                                            object: "Couldn't save your last change: \(error.localizedDescription)")
            return false
        }
    }
}

extension NSManagedObjectContext {
    /// Reads, and says so on screen if that fails: an empty list that is
    /// really a failed read looks like missing data.
    func readAll<Result: NSFetchRequestResult>(_ request: NSFetchRequest<Result>) -> [Result] {
        do { return try fetch(request) } catch { reportRead(error, request.entityName); return [] }
    }

    /// Counts, reporting a failure the same way.
    func countAll<Result: NSFetchRequestResult>(_ request: NSFetchRequest<Result>) -> Int {
        do { return try count(for: request) } catch { reportRead(error, request.entityName); return 0 }
    }

    private func reportRead(_ error: Error, _ entity: String?) {
        ReadFailures.log.error("Reading \(entity ?? "?", privacy: .public) failed: \(error)")
        guard ReadFailures.shouldTell() else { return }
        NotificationCenter.default.post(name: .tideSaveFailed,
                                        object: "Some data couldn't be read, so numbers may be missing: \(error.localizedDescription)")
    }
}

private enum ReadFailures {
    static let log = Logger(subsystem: "app.tide.Tide", category: "data")
    nonisolated(unsafe) private static var lastTold = Date.distantPast
    private static let lock = NSLock()

    /// One message a minute: a broken read usually fails many times over.
    static func shouldTell(now: Date = .now) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard now.timeIntervalSince(lastTold) > 60 else { return false }
        lastTold = now
        return true
    }
}
