import CoreData
import Foundation
import TideKit
import UIKit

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

    func image(for data: Data) -> UIImage? {
        let key = data as NSData
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = UIImage(data: data) else { return nil }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key, cost: cost)
        approximateBytes += Int64(cost)
        return image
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
        parts.append("\(entries.count):\(entries.reduce(Decimal(0)) { $0 + AccountStore.flow(of: $1, for: account) })")
        for holding in account.holdingList {
            let trades = holding.tradeList
            parts.append("\(trades.count):\(trades.reduce(Decimal(0)) { $0 + ($1.amount?.decimalValue ?? 0) + ($1.quantity?.decimalValue ?? 0) })")
            parts.append("\(holding.priceList.count):\(holding.priceList.last?.dayID ?? ""):\(holding.priceList.last?.close?.decimalValue ?? 0)")
            parts.append("\(holding.unitGrams?.decimalValue ?? 0):\(holding.fineness?.decimalValue ?? 0)")
        }
        return parts.joined(separator: "|")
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
        observer = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: nil, queue: .main) { notification in
            MainActor.assumeIsolated { MonthTotalsCache.shared.invalidate(for: notification) }
        }
    }

    func clear() {
        memory.removeAll()
        idCache.removeAll()
        loaded = true
        DiskCache.save(memory, name: "month-totals")
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if !LaunchOptions.isDemo { memory = DiskCache.load([String: Totals].self, name: "month-totals") ?? [:] }
    }

    /// Saves to disk a moment later, once for a burst of changes.
    private func persist() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                MonthTotalsCache.shared.saveScheduled = false
                DiskCache.save(MonthTotalsCache.shared.memory, name: "month-totals")
            }
        }
    }

    func totals(for month: MonthKey, household: Household, context: NSManagedObjectContext) -> Totals {
        loadIfNeeded()
        let key = "\(household.objectID.uriRepresentation().absoluteString)|\(month.id)"
        if let hit = memory[key] { return hit }
        let range = month.interval()
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND isPending == NO AND date >= %@ AND date < %@",
                                                            household, range.start as NSDate, range.end as NSDate))
        var totals = Totals()
        for entry in (try? context.fetch(request)) ?? [] {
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
        let key = "\(household.objectID.uriRepresentation().absoluteString)|\(month.id)"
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
    func invalidate(for notification: Notification) {
        loadIfNeeded()
        guard let info = notification.userInfo else { return }
        var objects: [NSManagedObject] = []
        for key in [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey, NSRefreshedObjectsKey, NSInvalidatedObjectsKey] {
            objects += (info[key] as? Set<NSManagedObject>) ?? []
        }
        if info[NSInvalidatedAllObjectsKey] != nil { clear(); return }
        var months = Set<String>()
        var everything = false
        for object in objects {
            switch object {
            case let entry as LedgerEntry:
                for date in [entry.date, entry.committedValues(forKeys: ["date"])["date"] as? Date].compactMap({ $0 }) {
                    months.insert(MonthKey(date: date).id)
                }
            case let split as EntrySplit:
                if let date = split.entry?.date { months.insert(MonthKey(date: date).id) } else { everything = true }
            case is BudgetCategory, is Account, is Household:
                everything = everything || object.isDeleted || object.isInserted
                    || object.changedValues().keys.contains(where: { ["kindRaw", "parent", "parentAccount"].contains($0) })
            default:
                break
            }
        }
        if everything || objects.count > 500 { clear(); return }
        guard !months.isEmpty else { return }
        for key in memory.keys where months.contains(where: { key.hasSuffix("|\($0)") }) {
            memory[key] = nil
            idCache[key] = nil
        }
        persist()
    }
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
