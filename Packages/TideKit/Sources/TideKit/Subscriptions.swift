import Foundation

/// One charge at a place, as the subscription logic sees it.
public struct Charge: Hashable, Sendable, Identifiable {
    public var id: String
    public var date: Date
    public var amount: Decimal
    /// A direct debit's mandate reference: charges with different mandates
    /// are different subscriptions, whatever their amounts.
    public var key: String?

    public init(id: String, date: Date, amount: Decimal, key: String? = nil) {
        self.id = id
        self.date = date
        self.amount = amount
        self.key = key
    }
}

/// Charges at one place that look like the same subscription: about the same
/// amount (small price changes allowed), on a schedule.
public struct ChargeGroup: Hashable, Sendable, Identifiable {
    /// Oldest first.
    public var charges: [Charge]
    public var cadence: Cadence?
    public var interval: Int

    public var id: String { charges.first?.id ?? "" }
    /// The latest price.
    public var amount: Decimal { charges.last?.amount ?? 0 }
    /// The price before the latest change, if it changed.
    public var previousAmount: Decimal? {
        guard let latest = charges.last?.amount else { return nil }
        return charges.last(where: { $0.amount != latest })?.amount
    }
    public var lastDate: Date? { charges.last?.date }

    public init(charges: [Charge], cadence: Cadence?, interval: Int) {
        self.charges = charges
        self.cadence = cadence
        self.interval = interval
    }
}

/// Finds subscriptions in a place's charges and splits a place with several
/// (Apple: iCloud+, Music…) by amount and schedule.
public enum SubscriptionDetector {
    /// Groups charges by amount: a charge joins the group whose latest amount
    /// is closest and within `tolerance` (0.2 = 20 %). Two charges a few days
    /// apart never share a group, so two equal subscriptions stay separate.
    public static func group(_ charges: [Charge], tolerance: Double = 0.2, calendar: Calendar = .current) -> [ChargeGroup] {
        let sorted = charges.sorted { $0.date < $1.date }
        // Worked out once per charge (calendar maths and Decimal → Double
        // are the slow parts when comparing every charge with every group).
        let days = sorted.map { Int((calendar.startOfDay(for: $0.date).timeIntervalSinceReferenceDate / 86_400).rounded()) }
        let amounts = sorted.map { abs($0.amount.doubleValue) }
        var groups: [[Int]] = []
        for index in sorted.indices {
            var best: (group: Int, difference: Double)?
            for (position, group) in groups.enumerated() {
                guard let last = group.last else { continue }
                if let a = sorted[last].key, let b = sorted[index].key, a != b { continue }
                // Same mandate: the same subscription, even after a bigger price change.
                let sameMandate = sorted[last].key != nil && sorted[last].key == sorted[index].key
                let difference = sameMandate ? 0 : relative(amounts[last], amounts[index])
                guard difference <= tolerance, days[index] - days[last] >= 5 else { continue }
                if best == nil || difference < best!.difference { best = (position, difference) }
            }
            if let best { groups[best.group].append(index) } else { groups.append([index]) }
        }
        return groups.map { indexes in
            let group = indexes.map { sorted[$0] }
            let schedule = group.count >= 2 ? cadence(of: group.map(\.date), calendar: calendar) : nil
            return ChargeGroup(charges: group, cadence: schedule?.cadence, interval: schedule?.interval ?? 1)
        }
        .sorted { ($0.charges.count, $0.amount) > ($1.charges.count, $1.amount) }
    }

    static func relative(_ x: Double, _ y: Double) -> Double {
        guard max(x, y) > 0 else { return 0 }
        return abs(x - y) / max(x, 0.01)
    }

    /// The schedule that fits the gaps between dates, or nil when they don't
    /// repeat (fewer than two, or too irregular).
    public static func cadence(of dates: [Date], calendar: Calendar = .current) -> (cadence: Cadence, interval: Int)? {
        let sorted = dates.sorted()
        guard sorted.count >= 2 else { return nil }
        var gaps: [Int] = []
        for index in 1..<sorted.count {
            let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: sorted[index - 1]),
                                              to: calendar.startOfDay(for: sorted[index])).day ?? 0
            gaps.append(gap)
        }
        let median = gaps.sorted()[gaps.count / 2]
        let fitting = gaps.filter { abs(Double($0 - median)) <= Double(median) * 0.25 }.count
        guard Double(fitting) / Double(gaps.count) >= 0.6 else { return nil }
        switch median {
        case 5...9: return (.weekly, 1)
        case 12...16: return (.weekly, 2)
        case 25...35: return (.monthly, 1)
        case 55...65: return (.monthly, 2)
        case 85...95: return (.monthly, 3)
        case 175...190: return (.monthly, 6)
        case 350...380: return (.yearly, 1)
        default: return nil
        }
    }

    /// Groups worth suggesting: on a schedule, at least three charges (two for yearly), a steady
    /// price (at most one change, so shopping that varies isn't suggested),
    /// and still charged (the latest within two periods and two weeks).
    public static func suggestions(_ charges: [Charge], now: Date = .now, calendar: Calendar = .current) -> [ChargeGroup] {
        group(charges, calendar: calendar).filter { group in
            guard group.charges.count >= 2, isSteady(group), let cadence = group.cadence, let last = group.lastDate,
                  group.charges.count >= (cadence == .yearly ? 2 : 3) else { return false }
            let period = SubscriptionSchedule.periodDays(cadence, interval: group.interval)
            return now.timeIntervalSince(last) <= Double(period * 2 + 14) * 86_400
        }
    }

    /// The price changed at most once between charges (by more than 1 %).
    public static func isSteady(_ group: ChargeGroup) -> Bool {
        var changes = 0
        for index in group.charges.indices.dropFirst()
        where relativeDifference(group.charges[index - 1].amount, group.charges[index].amount) > 0.01 {
            changes += 1
        }
        return changes <= 1
    }

    /// The subscription a new charge belongs to: the closest expected amount
    /// within `tolerance`, then the closest renewal date.
    public static func bestMatch(amount: Decimal, date: Date,
                                 candidates: [(id: String, amount: Decimal, renewsOn: Date?)],
                                 tolerance: Double = 0.2) -> String? {
        let fitting = candidates.compactMap { candidate -> (id: String, difference: Double, distance: Double)? in
            let difference = relativeDifference(candidate.amount, amount)
            guard difference <= tolerance else { return nil }
            let distance = candidate.renewsOn.map { abs($0.timeIntervalSince(date)) } ?? .greatestFiniteMagnitude
            return (candidate.id, difference, distance)
        }
        return fitting.min { ($0.difference, $0.distance) < ($1.difference, $1.distance) }?.id
    }

    static func relativeDifference(_ a: Decimal, _ b: Decimal) -> Double {
        let x = abs(a.doubleValue), y = abs(b.doubleValue)
        guard max(x, y) > 0 else { return 0 }
        return abs(x - y) / max(x, 0.01)
    }
}

/// Renewal dates, monthly cost and status of a subscription.
public enum SubscriptionSchedule {
    public enum Status: Hashable, Sendable {
        case active
        /// Cancelled; access lasts until this date.
        case ending(Date)
        /// Cancelled and over.
        case ended
    }

    public static func status(isCancelled: Bool, endsOn: Date?, now: Date = .now) -> Status {
        guard isCancelled else { return .active }
        if let endsOn, endsOn > now { return .ending(endsOn) }
        return .ended
    }

    public static func periodDays(_ cadence: Cadence, interval: Int) -> Int {
        switch cadence {
        case .weekly: 7 * max(1, interval)
        case .monthly: 30 * max(1, interval)
        case .yearly: 365 * max(1, interval)
        }
    }

    /// The next renewal after a charge on `charge`. With `keepsDay`, the
    /// schedule stays on the day of `renewsOn` (set by hand); otherwise it
    /// follows the charge.
    public static func nextRenewal(after charge: Date, renewsOn: Date?, keepsDay: Bool, cadence: Cadence, interval: Int,
                                   calendar: Calendar = .current) -> Date {
        if keepsDay, let renewsOn {
            // Charges can come a little early or late; skip occurrences the charge covers.
            let slack = Double(min(7, periodDays(cadence, interval: interval) / 4)) * 86_400
            let schedule = Recurrence(cadence: cadence, interval: interval, start: renewsOn)
            if renewsOn > charge.addingTimeInterval(slack) { return renewsOn }
            return schedule.next(after: charge.addingTimeInterval(slack), calendar: calendar) ?? renewsOn
        }
        return Recurrence(cadence: cadence, interval: interval, start: charge).occurrence(1, calendar: calendar) ?? charge
    }

    /// What it costs per month on average.
    public static func monthly(_ amount: Decimal, cadence: Cadence, interval: Int) -> Decimal {
        let every = Decimal(max(1, interval))
        switch cadence {
        case .weekly: return amount * 52 / 12 / every
        case .monthly: return amount / every
        case .yearly: return amount / 12 / every
        }
    }

    /// An expected charge is late by more than `grace` days.
    public static func isMissing(renewsOn: Date?, now: Date = .now, graceDays: Int = 5) -> Bool {
        guard let renewsOn else { return false }
        return now.timeIntervalSince(renewsOn) > Double(graceDays) * 86_400
    }

    /// When to remind: `daysBefore` days ahead, at 9:00.
    public static func reminderDate(for date: Date, daysBefore: Int = 3, calendar: Calendar = .current) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: -daysBefore, to: calendar.startOfDay(for: date)) else { return nil }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)
    }
}
