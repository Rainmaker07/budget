import CoreData
import ImageIO
import Foundation
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Results Tide can work out again any time, saved in the iPhone's cache
/// folder so screens open quickly after a restart. Never part of backups;
/// iOS may clear it when space is low, and Settings → Storage can too.
enum DiskCache {
    static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("TideCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func url(_ name: String) -> URL {
        let safe = name.map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return folder.appendingPathComponent(String(safe.suffix(120)) + ".json")
    }

    static func load<T: Decodable>(_ type: T.Type, name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, name: String) {
        guard !LaunchOptions.isDemo, let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(name), options: .atomic)
    }

    static var size: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    @MainActor
    static func clearAll() {
        try? FileManager.default.removeItem(at: folder)
        InvestmentSeriesCache.shared.clear()
        MonthTotalsCache.shared.clear()
        ImageCache.shared.clear()
    }
}

/// Decoded logo images, kept in memory instead of decoding on every redraw.
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    private let cache = NSCache<NSData, UIImage>()
    fileprivate let luminances = NSCache<NSData, NSNumber>()
    private(set) var approximateBytes: Int64 = 0

    init() { cache.totalCostLimit = 40 * 1024 * 1024 }

    /// Logos are drawn at most about 100 pt (300 px), so bigger photos are
    /// decoded at that size once instead of in full on every redraw.
    static let maxPixels = 300

    private let lock = NSLock()

    /// The decoded picture, if it's ready.
    func cached(_ data: Data) -> UIImage? { cache.object(forKey: data as NSData) }

    /// Decodes (and measures the brightness) in the background.
    func load(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> Decoded in
            let image = self.image(for: data)
            _ = self.luminance(for: data)
            return Decoded(image: image)
        }.value.image
    }

    private struct Decoded: @unchecked Sendable {
        var image: UIImage?
    }

    func image(for data: Data) -> UIImage? {
        let key = data as NSData
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = Self.downsampled(data, maxPixels: Self.maxPixels) ?? UIImage(data: data) else { return nil }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key, cost: cost)
        lock.withLock { approximateBytes += Int64(cost) }
        return image
    }

    /// Decodes straight to a small bitmap (ImageIO), keeping transparency.
    static func downsampled(_ data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    func clear() {
        cache.removeAllObjects()
        luminances.removeAllObjects()
        approximateBytes = 0
    }
}

/// The day-by-day investment series per account (up to 3 years), worked
/// out in the background and kept until the account's data changes.
@MainActor
final class InvestmentSeriesCache {
    static let shared = InvestmentSeriesCache()

    private struct Entry: Codable {
        var fingerprint: String
        var points: [InvestmentHistory.Point]
    }

    private var memory: [String: Entry] = [:]

    func clear() { memory.removeAll() }

    func series(for account: Account, now: Date = .now) async -> [InvestmentHistory.Point] {
        let account = account.balanceAccount
        let key = "series-" + account.objectID.uriRepresentation().absoluteString
        let fingerprint = Self.fingerprint(account, now: now)
        let current = InvestmentStore.portfolio(account)
        let nowPoint = InvestmentHistory.Point(date: now, value: account.kind == .metals ? AccountStore.balance(of: account) : current.total,
                                               putIn: account.kind == .metals ? 0 : current.putIn)
        if let hit = memory[key], hit.fingerprint == fingerprint { return hit.points + [nowPoint] }
        if let disk = DiskCache.load(Entry.self, name: key), disk.fingerprint == fingerprint {
            memory[key] = disk
            return disk.points + [nowPoint]
        }
        let timeline = InvestmentHistory.timeline(for: account)
        let threeYears = Calendar.current.date(byAdding: .year, value: -3, to: now) ?? now
        let first = ([timeline.events.first?.date] + timeline.holdings.map { $0.trades.first?.date }).compactMap { $0 }.min() ?? now
        let dates = InvestmentHistory.dates(from: max(threeYears, Calendar.current.date(byAdding: .day, value: -1, to: first) ?? first), now: now)
        let raw = await Task.detached(priority: .userInitiated) { timeline.points(at: dates) }.value
        let points = raw.map { InvestmentHistory.Point(date: $0.date, value: $0.value, putIn: $0.putIn) }
        let entry = Entry(fingerprint: fingerprint, points: points)
        memory[key] = entry
        DiskCache.save(entry, name: key)
        return points + [nowPoint]
    }

    /// Changes whenever anything the series depends on changes (and daily).
    static func fingerprint(_ account: Account, now: Date) -> String {
        var parts: [String] = [now.formatted(.iso8601.year().month().day()),
                               "\(account.opening)", "\(account.cashAdjustment?.decimalValue ?? 0)"]
        let entries = AccountStore.entries(for: account)
        var digest = Digest()
        for entry in entries {
            digest.add(entry.date)
            digest.add(AccountStore.flow(of: entry, for: account))
        }
        parts.append("\(entries.count):\(digest.value)")
        for holding in account.holdingList {
            let trades = holding.tradeList
            let prices = holding.priceList
            var digest = Digest()
            for trade in trades {
                digest.add(trade.date)
                digest.add(trade.sideRaw ?? "")
                digest.add(trade.amount?.decimalValue ?? 0)
                digest.add(trade.quantity?.decimalValue ?? 0)
                digest.add(trade.price?.decimalValue ?? 0)
            }
            for price in prices {
                digest.add(price.dayID ?? "")
                digest.add(price.close?.decimalValue ?? 0)
            }
            parts.append("\(trades.count):\(prices.count):\(digest.value)")
            parts.append("\(holding.unitGrams?.decimalValue ?? 0):\(holding.fineness?.decimalValue ?? 0)")
        }
        return parts.joined(separator: "|")
    }

    /// A small digest (FNV-1a) that is the same on every launch, unlike
    /// `Hasher`: the fingerprint is kept on disk.
    private struct Digest {
        private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

        mutating func add(_ bits: UInt64) {
            value = (value ^ bits) &* 0x0000_0100_0000_01b3
        }

        mutating func add(_ text: String) {
            for byte in text.utf8 { add(UInt64(byte)) }
            add(UInt64(0xff))
        }

        mutating func add(_ amount: Decimal) { add(NSDecimalNumber(decimal: amount).doubleValue.bitPattern) }

        mutating func add(_ date: Date?) { add((date?.timeIntervalSinceReferenceDate ?? 0).bitPattern) }
    }
}

/// Per-month totals (income, spending, and amounts per category), kept per
/// month. A change only clears the months it touches, so past months are
/// added up once and reused by Reports, Plan history and comparisons.
@MainActor
final class MonthTotalsCache {
    static let shared = MonthTotalsCache()

    struct Totals: Codable {
        var income: Decimal = 0
        var spending: Decimal = 0
        /// Category URI → counted amount (all kinds, split parts included).
        var byCategory: [String: Decimal] = [:]
    }

    private var memory: [String: Totals] = [:]
    private var idCache: [String: [NSManagedObjectID: Decimal]] = [:]
    private var loaded = false
    private var saveScheduled = false
    private var observer: NSObjectProtocol?

    init() {
        // Any context's changes clear the months they touch.
        // No queue: iCloud's background work mustn't wait for the main
        // thread, and its objects are only read on its own.
        observer = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: nil, queue: nil) { notification in
            let scope = ChangeScope(notification)
            if Thread.isMainThread {
                MainActor.assumeIsolated { MonthTotalsCache.shared.invalidate(scope) }
            } else {
                Task { @MainActor in MonthTotalsCache.shared.invalidate(scope) }
            }
        }
    }

    func clear() {
        memory.removeAll()
        idCache.removeAll()
        loaded = true
        save()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard !LaunchOptions.isDemo, let saved = DiskCache.load(Saved.self, name: "month-totals") else { return }
        // With iCloud, changes can have arrived while Tide was closed: kept
        // totals are used only when nothing has changed since they were saved.
        if !ICloudSync.activeThisLaunch || Self.unchanged(since: saved.token) { memory = saved.totals }
    }

    private struct Saved: Codable {
        var totals: [String: Totals]
        /// Where the store's change history stood.
        var token: Data?
    }

    private func save() {
        guard !LaunchOptions.isDemo else { return }
        var token: Data?
        if ICloudSync.activeThisLaunch,
           let current = PersistenceController.shared.container.persistentStoreCoordinator.currentPersistentHistoryToken(fromStores: nil) {
            token = try? NSKeyedArchiver.archivedData(withRootObject: current, requiringSecureCoding: true)
        }
        DiskCache.save(Saved(totals: memory, token: token), name: "month-totals")
    }

    /// Whether no transaction or category changed after `token`.
    private static func unchanged(since data: Data?) -> Bool {
        guard let data, let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSPersistentHistoryToken.self, from: data) else { return false }
        let request = NSPersistentHistoryChangeRequest.fetchHistory(after: token)
        request.resultType = .transactionsAndChanges
        let context = PersistenceController.shared.container.newBackgroundContext()
        return context.performAndWait {
            guard let result = try? context.execute(request) as? NSPersistentHistoryResult,
                  let transactions = result.result as? [NSPersistentHistoryTransaction] else { return false }
            let watched: Set<String> = ["LedgerEntry", "EntrySplit", "BudgetCategory", "Account", "Household"]
            return !transactions.contains { transaction in
                (transaction.changes ?? []).contains { watched.contains($0.changedObjectID.entity.name ?? "") }
            }
        }
    }

    /// Saves to disk a moment later, once for a burst of changes.
    private func persist() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                MonthTotalsCache.shared.saveScheduled = false
                MonthTotalsCache.shared.save()
            }
        }
    }

    func totals(for month: MonthKey, household: Household, context: NSManagedObjectContext) -> Totals {
        loadIfNeeded()
        let key = "\(household.objectID.uriRepresentation().absoluteString)|d\(MonthKey.startDay)|\(month.id)"
        if let hit = memory[key] { return hit }
        let range = month.interval()
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND isPending == NO AND date >= %@ AND date < %@",
                                                            household, range.start as NSDate, range.end as NSDate))
        request.relationshipKeyPathsForPrefetching = ["category", "splits"]
        var totals = Totals()
        for entry in context.readAll(request) {
            switch entry.kind {
            case .income: totals.income += entry.counted
            case .expense: totals.spending += entry.counted
            case .transfer: break
            }
            for part in entry.allocations {
                guard let category = part.category else { continue }
                totals.byCategory[category.objectID.uriRepresentation().absoluteString, default: 0] += part.amount
            }
        }
        memory[key] = totals
        persist()
        return totals
    }

    /// Amount per category for the month, by object ID.
    func byCategoryID(for month: MonthKey, household: Household, context: NSManagedObjectContext) -> [NSManagedObjectID: Decimal] {
        let key = "\(household.objectID.uriRepresentation().absoluteString)|d\(MonthKey.startDay)|\(month.id)"
        if let hit = idCache[key], memory[key] != nil { return hit }
        let totals = totals(for: month, household: household, context: context)
        var result: [NSManagedObjectID: Decimal] = [:]
        for (uri, amount) in totals.byCategory {
            guard let url = URL(string: uri),
                  let id = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) else { continue }
            result[id] = amount
        }
        idCache[key] = result
        return result
    }

    /// Clears the months changed by a save (or everything, for changes
    /// that affect all months, like a category or account being removed).
    func invalidate(_ scope: ChangeScope) {
        loadIfNeeded()
        DataStamp.bump()
        if scope.everything { clear(); return }
        let months = Set(scope.entryMonths.map(\.id))
        guard !months.isEmpty else { return }
        for key in memory.keys where months.contains(where: { key.hasSuffix("|\($0)") }) {
            memory[key] = nil
            idCache[key] = nil
        }
        persist()
    }
}

/// What a burst of Core Data changes touched: which months' transactions
/// and budgets, whether transactions were added, or everything (categories,
/// accounts, a big import).
struct ChangeScope: Sendable {
    var entryMonths = Set<MonthKey>()
    var budgetMonths = Set<MonthKey>()
    var everything = false
    /// New transactions (subscription charges may need linking).
    var insertedEntries = false

    var months: Set<MonthKey> { entryMonths.union(budgetMonths) }
    var earliestMonth: MonthKey? { months.min() }
    var isEmpty: Bool { !everything && months.isEmpty }

    init() {}

    init(_ notification: Notification) {
        guard let info = notification.userInfo else { return }
        if info[NSInvalidatedAllObjectsKey] != nil {
            everything = true
            return
        }
        var objects: [NSManagedObject] = []
        for key in [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey, NSRefreshedObjectsKey, NSInvalidatedObjectsKey] {
            objects += (info[key] as? Set<NSManagedObject>) ?? []
        }
        let inserted = (info[NSInsertedObjectsKey] as? Set<NSManagedObject>) ?? []
        insertedEntries = inserted.contains { $0 is LedgerEntry }
        for object in objects {
            switch object {
            case let entry as LedgerEntry:
                for date in [entry.date, entry.committedValues(forKeys: ["date"])["date"] as? Date].compactMap({ $0 }) {
                    entryMonths.insert(MonthKey(date: date))
                }
            case let split as EntrySplit:
                if let date = split.entry?.date { entryMonths.insert(MonthKey(date: date)) } else { everything = true }
            case let budget as MonthlyBudget:
                for id in [budget.monthID, budget.committedValues(forKeys: ["monthID"])["monthID"] as? String].compactMap({ $0 }) {
                    if let month = MonthKey(id: id) { budgetMonths.insert(month) }
                }
            case is BudgetCategory, is Account, is Household:
                everything = everything || object.isDeleted || object.isInserted
                    || object.changedValues().keys.contains(where: { ["kindRaw", "parent", "parentAccount", "budgetModeRaw"].contains($0) })
            default:
                break
            }
        }
        if objects.count > 500 { everything = true }
    }

    mutating func merge(_ other: ChangeScope) {
        entryMonths.formUnion(other.entryMonths)
        budgetMonths.formUnion(other.budgetMonths)
        everything = everything || other.everything
        insertedEntries = insertedEntries || other.insertedEntries
    }
}

/// Goes up with every change to the data (any context). Caches compare it
/// to know they're still current.
@MainActor
enum DataStamp {
    private static var stored = 0
    /// Make sure the change observer exists (it bumps the stamp).
    static var value: Int {
        _ = MonthTotalsCache.shared
        return stored
    }
    static func bump() { stored += 1 }
}

/// A value worked out once and kept until the data changes.
@MainActor
final class StampedCache<Key: Hashable, Value> {
    private var stored: [Key: (stamp: Int, value: Value)] = [:]

    /// Pending edits are processed first, so they count as a change.
    func value(for key: Key, context: NSManagedObjectContext, _ make: () -> Value) -> Value {
        context.processPendingChanges()
        if let hit = stored[key], hit.stamp == DataStamp.value { return hit.value }
        let value = make()
        stored[key] = (DataStamp.value, value)
        return value
    }

    func clear() { stored.removeAll() }
}

extension ImageCache {
    /// How light a (transparent) logo is, worked out once per image.
    func luminance(for data: Data) -> Double? {
        let key = data as NSData
        if let cached = luminances.object(forKey: key) { return cached.doubleValue }
        guard let cgImage = image(for: data)?.cgImage else { return nil }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn, let value = LogoCutout.luminance(pixels: pixels, count: side * side) else { return nil }
        luminances.setObject(NSNumber(value: value), forKey: key)
        return value
    }
}
