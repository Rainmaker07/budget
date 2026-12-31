import Foundation
import Observation
import TideKit

extension Notification.Name {
    /// Exchange rates arrived that change figures already shown.
    static let tideRatesChanged = Notification.Name("tide.ratesChanged")
}

/// Fetches European Central Bank reference rates (no API key) and suggests
/// what a foreign purchase cost in your main currency. The last 90 days are
/// refreshed at most every 6 hours; the first time an older date is asked
/// for, the ECB's full history is fetched once and kept from that date on.
@MainActor
@Observable
final class ExchangeRateService {
    static let shared = ExchangeRateService()

    private(set) var rates: ECBRates?
    private(set) var lastFetch: Date?
    @ObservationIgnored private var isFetching = false

    /// Older dates somebody asked for, back to the oldest one.
    @ObservationIgnored private var wantedFrom: Date?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var historyRetryAfter = Date.distantPast
    /// How far back the kept history was asked to go (there's nothing before 1999).
    @ObservationIgnored private var historyFrom: Date?

    private static let historyName = "ecb-history"
    private static let recentName = "ecb-rates-90d"

    private struct History: Codable {
        var from: Date
        var rates: ECBRates
    }

    private struct Recent: Codable {
        var fetched: Date
        var rates: ECBRates
    }

    init() {
        if let recent = DiskCache.load(Recent.self, name: Self.recentName) {
            rates = recent.rates
            lastFetch = recent.fetched
        }
        if let history = DiskCache.load(History.self, name: Self.historyName) {
            rates = rates.map { history.rates.merging($0) } ?? history.rates
            historyFrom = history.from
        }
    }

    /// The ECB rate for a day. A date before the days on hand uses the
    /// earliest one for now, and has the older ones fetched.
    func rate(from: CurrencyCode, to: CurrencyCode, on date: Date) -> ExchangeRate? {
        guard let rates, let rate = rates.rate(from: from, to: to, on: date) else { return nil }
        if from != to, !rates.covers(date) { wantHistory(from: date) }
        return rate
    }

    /// The rate for that very day (the latest published one up to it), or
    /// nil while it isn't on hand; then the older days are fetched and
    /// `rates` changes. Used wherever an amount is saved.
    func exactRate(from: CurrencyCode, to: CurrencyCode, on date: Date) -> ExchangeRate? {
        if from == to { return ExchangeRate(from: from, to: to, rate: 1, date: date) }
        guard let rates, let earliest = rates.earliestDate, earliest <= date else {
            wantHistory(from: date)
            return nil
        }
        return rates.rate(from: from, to: to, on: date)
    }

    /// `amount` of `from` in `to`, at that day's rate or else at the typed
    /// ones (what one unit is worth in `home`). Nil when neither is there:
    /// an amount is never counted 1:1 for want of a rate.
    func convert(_ amount: Decimal, from: CurrencyCode, to: CurrencyCode, on date: Date,
                 typed: [CurrencyCode: Decimal] = [:], home: CurrencyCode) -> Decimal? {
        if from == to { return amount }
        if let rate = exactRate(from: from, to: to, on: date) { return rate.convert(Money(amount, from)).amount }
        func worth(_ code: CurrencyCode) -> Decimal? { code == home ? 1 : typed[code].flatMap { $0 > 0 ? $0 : nil } }
        guard let source = worth(from), let target = worth(to) else { return nil }
        return (amount * source / target).rounded(scale: 2)
    }

    /// The suggested base-currency amount for `money` paid on `date`.
    func suggestion(for money: Money, in base: CurrencyCode, on date: Date) -> (amount: Money, rate: ExchangeRate)? {
        guard money.amount > 0, money.currency != base,
              let rate = exactRate(from: money.currency, to: base, on: date) else { return nil }
        return (rate.convert(money), rate)
    }

    func refreshIfNeeded() async {
        if let lastFetch, Date.now.timeIntervalSince(lastFetch) < 6 * 3600, rates != nil { return }
        guard !isFetching, !LaunchOptions.isDemo else { return }
        isFetching = true
        defer { isFetching = false }
        // Offline: the kept rates stay; manual entry always works.
        guard let recent = await Self.fetch(ECBRates.ninetyDayURL) else { return }
        lastFetch = .now
        DiskCache.save(Recent(fetched: .now, rates: recent), name: Self.recentName)
        if historyFrom != nil, let rates {
            let all = rates.merging(recent)
            // Not opened for more than three months: the days between are
            // missing, so the history is fetched again when next needed.
            if all.longestGap > 12 * 86_400 {
                historyFrom = nil
                use(recent)
            } else {
                use(all)
                saveHistory()
            }
        } else {
            use(recent)
        }
    }

    // MARK: Older days

    private func wantHistory(from date: Date) {
        guard !LaunchOptions.isDemo, historyFrom.map({ date < $0 }) ?? true else { return }
        wantedFrom = min(wantedFrom ?? date, date)
        guard historyTask == nil, Date.now >= historyRetryAfter else { return }
        historyTask = Task { [weak self] in
            // A moment for the other dates of the same screen to be asked for.
            try? await Task.sleep(for: .seconds(1))
            await self?.fetchHistory()
            self?.historyTask = nil
        }
    }

    private func fetchHistory() async {
        guard let wanted = wantedFrom else { return }
        let from = wanted.addingTimeInterval(-10 * 86_400)
        guard let history = await Self.fetch(ECBRates.historyURL, from: from) else {
            historyRetryAfter = Date.now.addingTimeInterval(3_600)
            return
        }
        wantedFrom = nil
        historyFrom = from
        use(rates.map { history.merging($0) } ?? history)
        saveHistory()
    }

    private func use(_ new: ECBRates) {
        guard new != rates else { return }
        rates = new
        NotificationCenter.default.post(name: .tideRatesChanged, object: nil)
    }

    private func saveHistory() {
        guard let rates, let historyFrom else { return }
        let history = History(from: historyFrom, rates: rates)
        Task.detached(priority: .utility) { DiskCache.save(history, name: Self.historyName) }
    }

    /// Downloads and reads a feed off the main thread (the full history is
    /// several megabytes of text).
    private nonisolated static func fetch(_ url: URL, from date: Date? = nil) async -> ECBRates? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return await Task.detached(priority: .utility) {
            let parsed = ECBRates.parse(data)
            return date.map { from in parsed?.trimmed(from: from) } ?? parsed
        }.value
    }
}
