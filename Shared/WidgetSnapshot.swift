import Foundation

/// The few figures the Home Screen and Lock Screen widgets show. The app
/// writes them into the App Group after every change; the widgets never open
/// your data. Amounts arrive as finished text, so hidden amounts stay hidden.
struct WidgetSnapshot: Codable, Equatable {
    struct Bill: Codable, Equatable, Identifiable {
        var name: String
        var symbol: String
        var date: Date
        var amount: String
        var id: String { "\(name)|\(date.timeIntervalSince1970)" }
    }

    enum Mood: String, Codable { case calm, watch, over }

    /// "Safe to spend", "Over budget" …
    var title: String
    var amount: String
    /// "€1,935 spent of €3,160"; empty without budgets.
    var detail: String
    /// "On track", "Slightly ahead" …; empty without budgets.
    var status: String
    var mood: Mood
    /// Share of the budget spent, 0...1; nil without budgets.
    var spent: Double?
    /// The month these figures are about ends here; after it they're old.
    var monthEnd: Date
    var month: String
    /// The next ones, soonest first.
    var bills: [Bill]

    static let appGroup = "group.app.tide.Tide"

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("widgets.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Saves it; false when nothing changed (or there's no App Group).
    @discardableResult
    func save() -> Bool {
        guard let url = Self.fileURL, self != Self.load(), let data = try? JSONEncoder().encode(self) else { return false }
        // Readable on the Lock Screen, but not before the first unlock.
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        return (try? data.write(to: url, options: options)) != nil
    }

    /// The bills that are still to come on `date`.
    func bills(from date: Date, calendar: Calendar = .current) -> [Bill] {
        let today = calendar.startOfDay(for: date)
        return bills.filter { $0.date >= today }
    }

    /// Made-up figures for the widget gallery.
    static var sample: WidgetSnapshot {
        let day = { (offset: Int) in Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now }
        return WidgetSnapshot(title: "Safe to spend", amount: "€640", detail: "€1,240 spent of €2,100", status: "On track", mood: .calm,
                              spent: 0.59, monthEnd: day(20), month: Date.now.formatted(.dateTime.month(.wide)),
                              bills: [Bill(name: "Rent", symbol: "key.fill", date: day(2), amount: "€900"),
                                      Bill(name: "Internet", symbol: "wifi", date: day(5), amount: "€35"),
                                      Bill(name: "Gym", symbol: "figure.run", date: day(9), amount: "€25")])
    }
}
