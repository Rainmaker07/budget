import CoreData
import Foundation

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
