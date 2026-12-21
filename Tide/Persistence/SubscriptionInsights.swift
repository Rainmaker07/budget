import CoreData
import Foundation
import TideKit

/// Price-rise warnings and the "Still using this?" check-in (0.7.16).
extension SubscriptionStore {
    static let checkInMonthsKey = "settings.subscriptions.checkInMonths"

    /// Months between check-ins; 0 means off. Every 3 months by default.
    static var checkInMonths: Int {
        UserDefaults.standard.object(forKey: checkInMonthsKey) as? Int ?? 3
    }

    enum CheckInAnswer: String {
        case yes, notSure, cancel
    }

    /// A subscription whose price went up.
    struct Rise: Identifiable {
        let subscription: Subscription
        let rise: PriceRise
        var id: NSManagedObjectID { subscription.objectID }

        /// What the rise costs a year.
        var yearly: Decimal {
            rise.yearly(monthlyFactor: SubscriptionSchedule.monthly(1, cadence: subscription.cadence, interval: subscription.every))
        }
    }

    /// Active subscriptions whose latest charge is higher than the one
    /// before, biggest yearly cost first.
    static func rises(_ subscriptions: [Subscription], now: Date = .now) -> [Rise] {
        subscriptions
            .filter { $0.status(now: now) == .active }
            .compactMap { subscription -> Rise? in
                let charges = subscription.charges.compactMap { entry in entry.date.map { (date: $0, amount: entry.base) } }
                return PriceRises.latest(charges).map { Rise(subscription: subscription, rise: $0) }
            }
            .sorted { $0.yearly > $1.yearly }
    }

    /// Active subscriptions that are due a "Still using this?" question.
    static func dueCheckIns(_ subscriptions: [Subscription], now: Date = .now) -> [Subscription] {
        let months = checkInMonths
        return subscriptions.filter {
            $0.status(now: now) == .active
                && CheckInSchedule.isDue(lastAnswer: $0.checkedInAt, addedOn: $0.createdAt ?? now, months: months, now: now)
        }
    }

    /// Active subscriptions you weren't sure about, costliest first.
    static func notSure(_ subscriptions: [Subscription], now: Date = .now) -> [Subscription] {
        subscriptions
            .filter { $0.status(now: now) == .active && $0.checkInAnswerRaw == CheckInAnswer.notSure.rawValue }
            .sorted { $0.monthly > $1.monthly }
    }

    static func answer(_ subscription: Subscription, _ answer: CheckInAnswer, context: NSManagedObjectContext, now: Date = .now) {
        subscription.checkInAnswerRaw = answer.rawValue
        subscription.checkedInAt = now
        context.saveReporting()
    }
}
