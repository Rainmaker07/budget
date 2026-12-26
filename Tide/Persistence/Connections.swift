import CoreData
import Foundation
import Observation
import Security
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// API keys stored in the iPhone's Keychain (never in the database or backups).
enum Keychain {
    enum Key: String {
        case eodhd = "eodhd.apiKey"
        case logoDev = "logodev.publishableKey"
    }

    /// Keys already read (nil = known to be missing): asking the Keychain
    /// takes a trip to another process, and screens ask while drawing.
    private static var known: [Key: String?] = [:]
    private static let lock = NSLock()

    static func get(_ key: Key) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let held = known[key] { return held }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.tide.Tide",
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        // Any other failure (still locked after a restart) is asked again.
        guard status == errSecSuccess || status == errSecItemNotFound else { return nil }
        let value = (result as? Data).flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : $0 }
        known.updateValue(value, forKey: key)
        return value
    }

    static func set(_ value: String?, for key: Key) {
        lock.lock()
        defer { lock.unlock() }
        known.removeValue(forKey: key)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.tide.Tide",
            kSecAttrAccount as String: key.rawValue,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.trimmingCharacters(in: .whitespaces).utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Prices from EODHD (eodhd.com). Free plan: 20 calls a day (one per
/// ticker), so Tide fetches prices twice a day (after Xetra opens and after
/// it closes), in one batch, and keeps a daily budget with 2 calls in reserve.
@MainActor
@Observable
final class MarketData {
    static let shared = MarketData()

    static let dailyBudget = 18

    private(set) var isRefreshing = false
    private(set) var lastError: String?

    var hasKey: Bool { Keychain.get(.eodhd) != nil }

    // MARK: Request budget

    private var todayKey: String { "eodhd.calls.\(Date.now.formatted(.iso8601.year().month().day()))" }

    var callsToday: Int { UserDefaults.standard.integer(forKey: todayKey) }

    private func spend(_ count: Int) -> Bool {
        guard callsToday + count <= Self.dailyBudget else { return false }
        UserDefaults.standard.set(callsToday + count, forKey: todayKey)
        return true
    }

    /// Removes call counts and today-only prices left from earlier days.
    static func removeOldSettings(defaults: UserDefaults = .standard, now: Date = .now) {
        let today = now.formatted(.iso8601.year().month().day())
        for key in defaults.dictionaryRepresentation().keys
        where (key.hasPrefix("eodhd.calls.") || key.hasPrefix("intraday.")) && !key.hasSuffix(today) {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: Requests

    struct Quote { var price: Decimal; var time: Date }

    private func get(_ path: String, query: [String: String] = [:]) async throws -> Data {
        guard let key = Keychain.get(.eodhd) else { throw MarketError.noKey }
        var components = URLComponents(string: "https://eodhd.com/api/\(path)")!
        components.queryItems = [URLQueryItem(name: "api_token", value: key), URLQueryItem(name: "fmt", value: "json")]
            + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw MarketError.unauthorized }
        if status == 402 || status == 429 { throw MarketError.limit }
        guard status == 200 else { throw MarketError.http(status) }
        return data
    }

    enum MarketError: LocalizedError {
        case noKey, unauthorized, limit, http(Int), noData, budget

        var errorDescription: String? {
            switch self {
            case .noKey: "Add your EODHD key in Settings → Data & iCloud → Connections."
            case .unauthorized: "EODHD didn't accept the key, or your plan doesn't include this exchange."
            case .limit: "EODHD's daily limit is used up. Prices update again tomorrow."
            case .http(let code): "EODHD answered with error \(code)."
            case .noData: "EODHD has no price for this symbol."
            case .budget: "Tides' daily price budget is used up (it keeps 2 of 20 requests in reserve)."
            }
        }
    }

    /// Latest (≈15 min delayed) price for one symbol.
    func quote(_ symbol: String) async throws -> Quote {
        guard spend(1) else { throw MarketError.budget }
        let data = try await get("real-time/\(symbol)")
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let close = Self.decimal(json["close"]) else { throw MarketError.noData }
        let time = (json["timestamp"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? .now
        return Quote(price: close, time: time)
    }

    /// Daily closes since `from` (one request).
    func history(_ symbol: String, from: Date) async throws -> [(day: String, close: Decimal)] {
        guard spend(1) else { throw MarketError.budget }
        let data = try await get("eod/\(symbol)", query: ["from": from.formatted(.iso8601.year().month().day()), "period": "d"])
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw MarketError.noData }
        return rows.compactMap { row in
            guard let day = row["date"] as? String, let close = Self.decimal(row["close"]) else { return nil }
            return (day, close)
        }
    }

    /// Checks the key with VGVE.XETRA (one request).
    func test() async -> String {
        do {
            let quote = try await quote("VGVE.XETRA")
            return "Works: VGVE on Xetra \(Money(quote.price, .eur).formatted()) (\(quote.time.formatted(date: .abbreviated, time: .shortened)))."
        } catch {
            return error.localizedDescription
        }
    }

    private static func decimal(_ value: Any?) -> Decimal? {
        if let number = value as? NSNumber, number.doubleValue > 0 { return Decimal(string: number.stringValue) }
        if let text = value as? String { return Decimal(string: text) }
        return nil
    }

    // MARK: Fetch times

    private static let fetchedKey = SettingsKey.marketDataFetched

    /// When a symbol's price was last asked for (not the quote's own time,
    /// which can be 15 minutes behind).
    private func fetchedAt(_ symbol: String) -> Date? {
        let times = UserDefaults.standard.dictionary(forKey: Self.fetchedKey) as? [String: Double]
        return times?[symbol.uppercased()].map(Date.init(timeIntervalSince1970:))
    }

    private func markFetched(_ symbols: [String]) {
        var times = UserDefaults.standard.dictionary(forKey: Self.fetchedKey) as? [String: Double] ?? [:]
        for symbol in symbols { times[symbol.uppercased()] = Date.now.timeIntervalSince1970 }
        UserDefaults.standard.set(times, forKey: Self.fetchedKey)
    }

    // MARK: Batch quotes

    /// Latest prices for several symbols in as few requests as possible: up
    /// to 15 tickers per request (`s=`). EODHD still counts one call per
    /// ticker, so this saves round trips, not budget.
    func quotes(_ symbols: [String]) async throws -> [String: Quote] {
        var result: [String: Quote] = [:]
        var start = 0
        while start < symbols.count {
            let chunk = Array(symbols[start..<min(start + 15, symbols.count)])
            start += 15
            guard spend(chunk.count) else { throw MarketError.budget }
            let extra = chunk.dropFirst().joined(separator: ",")
            let data = try await get("real-time/\(chunk[0])", query: extra.isEmpty ? [:] : ["s": extra])
            let object = try JSONSerialization.jsonObject(with: data)
            let items = (object as? [[String: Any]]) ?? (object as? [String: Any]).map { [$0] } ?? []
            for (index, item) in items.enumerated() {
                guard let close = Self.decimal(item["close"]) else { continue }
                let time = (item["timestamp"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? .now
                // Matched by the returned code; by position if it's missing.
                let code = (item["code"] as? String)?.uppercased() ?? (items.count == chunk.count ? chunk[index].uppercased() : nil)
                if let code { result[code] = Quote(price: close, time: time) }
            }
        }
        return result
    }

    // MARK: Refreshing holdings

    /// Prices twice a day: once after Xetra opens and once after it closes
    /// (see `MarketHours.needsPriceUpdate`), every holding and metal in one
    /// batch. The evening quote is that day's close, so the daily history
    /// is only asked for when days are missing (first time, or the app
    /// wasn't opened). `force` is for a deliberate "Update prices".
    func refresh(_ household: Household, context: NSManagedObjectContext, force: Bool = false) async {
        guard hasKey, !isRefreshing, !LaunchOptions.isDemo else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        lastError = nil
        let now = Date.now
        let holdings = InvestmentStore.holdings(household).filter { !$0.position.isClosed && $0.symbol != nil && !$0.manualPrice }

        // Missing daily closes (rare).
        for holding in holdings {
            guard let symbol = holding.symbol else { continue }
            let lastDay = holding.priceList.last?.dayID
            guard MarketHours.needsHistory(lastDayID: lastDay, now: now) else { continue }
            do {
                let from = lastDay.flatMap { ISO8601DateFormatter.day.date(from: $0) }
                    ?? holding.tradeList.first?.date ?? Calendar.current.date(byAdding: .year, value: -1, to: now)!
                let rows = try await history(symbol, from: from)
                guard holding.managedObjectContext != nil, !holding.isDeleted else { continue }
                InvestmentStore.storeCloses(rows, for: holding, context: context)
            } catch {
                lastError = error.localizedDescription
                if case MarketError.budget = error { break }
                if case MarketError.limit = error { break }
            }
        }

        // Prices, all in one batch.
        let due = holdings.filter { holding in
            guard let symbol = holding.symbol else { return false }
            return force || MarketHours.needsPriceUpdate(lastFetch: fetchedAt(symbol), now: now)
        }
        let metals = dueMetals(household, force: force)
        var symbols: [String] = []
        for symbol in due.compactMap(\.symbol) + metals.map(\.spotSymbol) where !symbols.contains(where: { $0.caseInsensitiveCompare(symbol) == .orderedSame }) {
            symbols.append(symbol)
        }
        if !symbols.isEmpty {
            do {
                let prices = try await quotes(symbols)
                markFetched(symbols.filter { prices[$0.uppercased()] != nil })
                for holding in due {
                    // Deleted while the prices loaded.
                    guard holding.managedObjectContext != nil, !holding.isDeleted,
                          let symbol = holding.symbol, let quote = prices[symbol.uppercased()] else { continue }
                    holding.lastPrice = quote.price.number
                    holding.lastPriceAt = quote.time
                    IntradayLog.record(holding, price: quote.price, at: quote.time)
                    if MarketHours.isClosingPrice(at: quote.time) {
                        InvestmentStore.storeCloses([(MarketHours.dayID(quote.time), quote.price)], for: holding, context: context)
                    }
                }
                await applyMetals(metals, prices: prices, household: household, context: context)
            } catch {
                lastError = error.localizedDescription
            }
        }
        context.saveReporting()
    }

    // MARK: Precious metals

    /// The metals to update now: on the same two moments as the ETFs.
    private func dueMetals(_ household: Household, force: Bool) -> [Metal] {
        let items = InvestmentStore.holdings(household).filter { $0.isMetal && !$0.position.isClosed }
        let now = Date.now
        return Metal.allCases.filter { metal in
            let group = items.filter { $0.metal == metal }
            guard !group.isEmpty, !group.contains(where: \.manualPrice) else { return false }
            return force || MarketHours.needsPriceUpdate(lastFetch: fetchedAt(metal.spotSymbol), now: now)
        }
    }

    /// Updates the metals alone (the metal screen's "Update prices").
    func refreshMetals(_ household: Household, context: NSManagedObjectContext, force: Bool = false) async {
        let metals = dueMetals(household, force: force)
        guard !metals.isEmpty, hasKey else { return }
        do {
            let prices = try await quotes(metals.map(\.spotSymbol))
            markFetched(metals.map(\.spotSymbol).filter { prices[$0.uppercased()] != nil })
            await applyMetals(metals, prices: prices, household: household, context: context)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func applyMetals(_ metals: [Metal], prices: [String: Quote], household: Household, context: NSManagedObjectContext) async {
        for metal in metals {
            do {
                let perGram: Decimal
                if let quote = prices[metal.spotSymbol.uppercased()],
                   let rate = ExchangeRateService.shared.rate(from: .usd, to: .eur, on: .now) {
                    perGram = Metal.perGram(fromOunce: rate.convert(Money(quote.price, .usd)).amount)
                } else if metal == .gold {
                    // Xetra-Gold (one unit = 1 g of gold, in euros).
                    perGram = try await quote("4GLD.XETRA").price
                } else {
                    throw MarketError.noData
                }
                InvestmentStore.setMetalPrice(perGram, for: metal, in: household, manual: false, context: context)
            } catch {
                lastError = "\(metal.title): \(error.localizedDescription)"
                if case MarketError.budget = error { return }
                if case MarketError.limit = error { return }
            }
        }
    }
}

/// Brand logos for places from logo.dev, fetched once and kept on the phone.
@MainActor
enum LogoService {
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: SettingsKey.autoLogos) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: SettingsKey.autoLogos) }
    }

    static var hasKey: Bool { Keychain.get(.logoDev) != nil }

    /// Looks up a logo by website (more accurate) or name. Returns nil if none.
    static func fetchLogo(name: String, website: String?) async -> Data? {
        if case .found(let data) = await lookUp(name: name, website: website) { return data }
        return nil
    }

    enum Lookup {
        case found(Data), none
        /// No answer (offline, say): worth asking again.
        case failed
    }

    static func lookUp(name: String, website: String?) async -> Lookup {
        guard let key = Keychain.get(.logoDev) else { return .failed }
        let path: String
        if let website = website.map(cleanDomain), !website.isEmpty {
            path = website
        } else {
            guard let encoded = PlaceName.clean(name).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return .none }
            path = "name/\(encoded)"
        }
        guard var components = URLComponents(string: "https://img.logo.dev/\(path)") else { return .none }
        components.queryItems = [
            URLQueryItem(name: "token", value: key),
            URLQueryItem(name: "size", value: "128"),
            URLQueryItem(name: "format", value: "png"),
            URLQueryItem(name: "fallback", value: "404"),
        ]
        guard let url = components.url else { return .none }
        guard let result = try? await URLSession.shared.data(from: url),
              let status = (result.1 as? HTTPURLResponse)?.statusCode else { return .failed }
        if status == 404 { return .none }
        guard status == 200, UIImage(data: result.0) != nil else { return .failed }
        return .found(result.0)
    }

    static func cleanDomain(_ text: String) -> String {
        var domain = text.trimmingCharacters(in: .whitespaces).lowercased()
        for prefix in ["https://", "http://", "www."] where domain.hasPrefix(prefix) { domain.removeFirst(prefix.count) }
        return domain.split(separator: "/").first.map(String.init) ?? domain
    }

    /// Fetches logos for places that haven't been looked up yet.
    @discardableResult
    static func fillMissing(_ household: Household, context: NSManagedObjectContext, limit: Int = 25, retryAll: Bool = false) async -> Int {
        guard isEnabled, hasKey, !LaunchOptions.isDemo else { return 0 }
        let places = PlaceStore.all(in: household, context: context)
            .filter { !$0.autoLogoDisabled && $0.logoData == nil && ($0.autoLogoChecked == nil || (retryAll && $0.autoLogoData == nil)) }
            .prefix(limit)
        var found = 0
        for place in places {
            // Deleted or merged while the one before loaded.
            guard isAlive(place) else { continue }
            let result = await lookUp(name: place.displayName, website: place.website)
            guard isAlive(place) else { continue }
            switch result {
            case .found(let data):
                place.autoLogoData = data
                found += 1
            case .none: place.autoLogoData = nil
            case .failed: continue
            }
            place.autoLogoChecked = .now
            LogoImage.process(place)
        }
        context.saveReporting()
        return found
    }

    static func refetch(_ place: Place, context: NSManagedObjectContext) async {
        place.autoLogoDisabled = false
        let result = await lookUp(name: place.displayName, website: place.website)
        guard isAlive(place) else { return }
        switch result {
        case .found(let data): place.autoLogoData = data
        case .none: place.autoLogoData = nil
        case .failed: return
        }
        place.autoLogoChecked = .now
        LogoImage.process(place)
        context.saveReporting()
    }

    private static func isAlive(_ object: NSManagedObject) -> Bool {
        object.managedObjectContext != nil && !object.isDeleted
    }

    /// One-time conversion: removes plain backgrounds from logos that were
    /// downloaded before Tide could. No downloads.
    static func processExisting(_ household: Household, context: NSManagedObjectContext) {
        let places = PlaceStore.all(in: household, context: context).filter { $0.autoLogoData != nil && !$0.autoLogoProcessed }
        guard !places.isEmpty else { return }
        places.forEach(LogoImage.process)
        context.saveReporting()
    }
}

extension ISO8601DateFormatter {
    static let day: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter
    }()
}
