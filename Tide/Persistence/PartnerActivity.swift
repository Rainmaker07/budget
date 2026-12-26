import CloudKit
import CoreData
import Foundation
import TideKit

/// Who added or changed what in a shared budget. iCloud notes on every record
/// who made it and who changed it last, and the store's own history says
/// which records changed lately; nothing extra is saved for this.
@MainActor
enum PartnerActivity {
    /// How far back the list goes.
    static let days = 30

    enum Verb: String, Sendable { case added, changed }

    struct Change: Identifiable {
        var id: NSManagedObjectID
        var date: Date
        var verb: Verb
        var isMine: Bool
        /// "You", or the partner's name.
        var who: String
        var title: String
        var detail: String
        var symbol: String
    }

    struct Report {
        var changes: [Change] = []
        /// iCloud doesn't say who deleted something, only that it happened elsewhere.
        var deletedElsewhere = 0
    }

    /// Whether anybody else can change this budget.
    static func isShared(_ household: Household) -> Bool {
        LaunchOptions.isDemo || (ICloudSync.activeThisLaunch && share(household) != nil)
    }

    private static func share(_ household: Household) -> CKShare? {
        (try? PersistenceController.shared.container.fetchShares(matching: [household.objectID]))?[household.objectID]
    }

    /// What the list covers.
    nonisolated private static let kinds: Set<String> = [
        "LedgerEntry", "MonthlyBudget", "Account", "SavingsGoal", "RecurringRule", "BudgetCategory", "Subscription",
    ]
    nonisolated private static let importAuthor = "NSCloudKitMirroringDelegate.import"

    /// What the database can say about a change, read off the main thread.
    private struct Raw: Sendable {
        var id: NSManagedObjectID
        var date: Date
        var verb: Verb
        /// The iCloud user's record name; nil: this one.
        var user: String?
    }

    static func load(_ household: Household, since: Date? = nil, context: NSManagedObjectContext, now: Date = .now) async -> Report {
        if LaunchOptions.isDemo { return demo(household, context: context) }
        guard ICloudSync.activeThisLaunch, let share = share(household) else { return Report() }
        let start = since ?? now.addingTimeInterval(-Double(days) * 86_400)
        let names = names(in: share)
        let me = share.currentUserParticipant?.userIdentity.userRecordID?.recordName
        let container = PersistenceController.shared.container
        let background = container.newBackgroundContext()
        let (found, deleted): ([Raw], Int) = await background.perform {
            read(since: start, container: container, context: background)
        }
        var report = Report(deletedElsewhere: deleted)
        report.changes = found.compactMap { raw in
            guard raw.date >= start, let object = try? context.existingObject(with: raw.id),
                  let words = words(for: object) else { return nil }
            let mine = raw.user == nil || raw.user == CKCurrentUserDefaultName || raw.user == me
            return Change(id: raw.id, date: raw.date, verb: raw.verb, isMine: mine,
                          who: mine ? "You" : raw.user.flatMap { names[$0] } ?? "Your partner",
                          title: words.title, detail: words.detail, symbol: words.symbol)
        }
        .sorted { $0.date > $1.date }
        return report
    }

    nonisolated private static func read(since start: Date, container: NSPersistentCloudKitContainer,
                                         context: NSManagedObjectContext) -> ([Raw], Int) {
        let request = NSPersistentHistoryChangeRequest.fetchHistory(after: start)
        guard let result = try? context.execute(request) as? NSPersistentHistoryResult,
              let history = result.result as? [NSPersistentHistoryTransaction] else { return ([], 0) }
        var latest: [NSManagedObjectID: Date] = [:]
        var deleted = 0
        for transaction in history {
            for change in transaction.changes ?? [] {
                guard let name = change.changedObjectID.entity.name, kinds.contains(name) else { continue }
                if change.changeType == .delete {
                    latest[change.changedObjectID] = nil
                    if transaction.author == importAuthor { deleted += 1 }
                } else {
                    latest[change.changedObjectID] = transaction.timestamp
                }
            }
        }
        // Newest first; a big import doesn't make the list endless.
        let recent = latest.sorted { $0.value > $1.value }.prefix(600)
        let records = container.records(for: recent.map(\.key))
        let raws = recent.map { id, date -> Raw in
            // Not in iCloud yet: a change of this device.
            guard let record = records[id], let changed = record.modificationDate else {
                return Raw(id: id, date: date, verb: .changed, user: nil)
            }
            let created = record.creationDate ?? .distantPast
            return Raw(id: id, date: changed, verb: verb(created: created, changed: changed),
                       user: (record.lastModifiedUserRecordID ?? record.creatorUserRecordID)?.recordName)
        }
        return (raws, deleted)
    }

    /// A record changed only in its first minutes still counts as added.
    nonisolated static func verb(created: Date, changed: Date) -> Verb {
        changed.timeIntervalSince(created) < 180 ? .added : .changed
    }

    private static func names(in share: CKShare) -> [String: String] {
        var names: [String: String] = [:]
        for person in share.participants {
            guard let id = person.userIdentity.userRecordID?.recordName else { continue }
            let name = person.userIdentity.nameComponents.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .short) }
            names[id] = [name, person.userIdentity.lookupInfo?.emailAddress].compactMap { $0 }.first { !$0.isEmpty }
        }
        return names
    }

    /// How an item is called in the list.
    static func words(for object: NSManagedObject) -> (title: String, detail: String, symbol: String)? {
        switch object {
        case let entry as LedgerEntry:
            let amount = entry.original.formatted()
            let day = entry.date.map { $0.formatted(.dateTime.day().month(.abbreviated)) }
            return (entry.title, [amount, entry.category?.displayName, day].compactMap { $0 }.joined(separator: " · "),
                    entry.category?.symbol ?? "list.bullet")
        case let budget as MonthlyBudget:
            guard let category = budget.category else { return nil }
            let month = budget.monthID.flatMap(MonthKey.init(id:))?.labelDate().formatted(.dateTime.month(.wide).year())
            let currency = budget.household?.currency ?? .eur
            return ("Budget for \(category.displayName)", [Money(budget.value, currency).formatted(cents: false), month].compactMap { $0 }.joined(separator: " · "),
                    "chart.pie.fill")
        case let account as Account: return (account.name ?? "Account", "Account", account.symbol)
        case let goal as SavingsGoal: return (goal.displayName, "Goal", "target")
        case let rule as RecurringRule: return (rule.displayName, "Recurring item", "repeat")
        case let category as BudgetCategory: return (category.displayName, "Category", category.symbol)
        case let subscription as Subscription: return (subscription.displayName, "Subscription", "repeat.circle")
        default: return nil
        }
    }

    /// "Added by Sam · 12 Dec, last changed by you · 14 Dec", for one transaction.
    static func byline(for entry: LedgerEntry, household: Household) -> String? {
        guard !LaunchOptions.isDemo else {
            return entry.payer.map { "Added by \($0.displayName)" }
        }
        guard ICloudSync.activeThisLaunch, !entry.objectID.isTemporaryID, let share = share(household),
              let record = PersistenceController.shared.container.record(for: entry.objectID),
              let created = record.creationDate, let changed = record.modificationDate else { return nil }
        let names = names(in: share)
        let me = share.currentUserParticipant?.userIdentity.userRecordID?.recordName
        func name(_ id: CKRecord.ID?) -> String {
            guard let id = id?.recordName, id != CKCurrentUserDefaultName, id != me else { return "you" }
            return names[id] ?? "your partner"
        }
        func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
        let added = "Added by \(name(record.creatorUserRecordID)) · \(day(created))"
        guard verb(created: created, changed: changed) == .changed else { return added }
        return "\(added)\nLast changed by \(name(record.lastModifiedUserRecordID)) · \(day(changed))"
    }

    // MARK: Since you last looked

    static var lastSeen: Date {
        get { UserDefaults.standard.object(forKey: SettingsKey.partnerSeen) as? Date ?? Date.now.addingTimeInterval(-7 * 86_400) }
        set { UserDefaults.standard.set(newValue, forKey: SettingsKey.partnerSeen) }
    }

    /// "Sam added 3 and changed 1", for what others did.
    static func summary(_ changes: [Change]) -> String? {
        let others = Dictionary(grouping: changes.filter { !$0.isMine }, by: \.who)
        guard !others.isEmpty else { return nil }
        return others.sorted { $0.key < $1.key }.map { who, list in
            let added = list.filter { $0.verb == .added }.count, changed = list.count - added
            let parts = [added > 0 ? "added \(added)" : nil, changed > 0 ? "changed \(changed)" : nil].compactMap { $0 }
            return "\(who) \(parts.joined(separator: " and "))"
        }
        .joined(separator: ", ")
    }

    private static func demo(_ household: Household, context: NSManagedObjectContext) -> Report {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND date <= %@", household, Date.now as NSDate))
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchLimit = 12
        let me = household.memberList.first
        let changes = context.readAll(request).enumerated().compactMap { index, entry -> Change? in
            guard let words = words(for: entry) else { return nil }
            let mine = entry.payer == nil || entry.payer == me
            return Change(id: entry.objectID, date: entry.date ?? .now, verb: index % 4 == 3 ? .changed : .added, isMine: mine,
                          who: mine ? "You" : entry.payer?.displayName ?? "Sam", title: words.title, detail: words.detail, symbol: words.symbol)
        }
        return Report(changes: changes, deletedElsewhere: 1)
    }
}
