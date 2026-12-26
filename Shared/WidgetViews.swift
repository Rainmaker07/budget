#if os(iOS)
import AppIntents
import SwiftUI

/// The widgets' looks, one view per size. In Shared so the app can show them
/// too (CI screenshots); the extension puts them on the Home Screen.
enum WidgetLook {
    static func color(_ mood: WidgetSnapshot.Mood) -> Color {
        switch mood {
        case .calm: Color(red: 0.36, green: 0.86, blue: 0.86)
        case .watch: Color(red: 1.0, green: 0.72, blue: 0.30)
        case .over: Color(red: 1.0, green: 0.45, blue: 0.42)
        }
    }

    /// Tides' deep blue-teal: the widgets look the same in light and dark.
    static let background = LinearGradient(colors: [Color(red: 0.04, green: 0.16, blue: 0.29), Color(red: 0.05, green: 0.36, blue: 0.42)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
    static let secondary = Color.white.opacity(0.72)
}

private struct AddCircle: View {
    var size: CGFloat = 34

    var body: some View {
        Button(intent: AddTransactionIntent()) {
            Image(systemName: "plus")
                .font(.system(size: size * 0.46, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(.white.opacity(0.2), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add transaction")
    }
}

private struct SpentBar: View {
    var spent: Double
    var color: Color

    var body: some View {
        Capsule().fill(.white.opacity(0.18))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(color).frame(width: max(6, proxy.size.width * min(1, max(0, spent))))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
    }
}

/// What's shown before the app has written anything, or once the month is over.
private struct OpenTides: View {
    var isOld: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "drop.fill").foregroundStyle(WidgetLook.color(.calm))
            Text(isOld ? "A new month has begun" : "Nothing here yet").font(.subheadline.weight(.semibold))
            Text("Open Tides once to fill this in.").font(.caption).foregroundStyle(WidgetLook.secondary)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Safe to spend, small: the number, how it's going, and a + button.
struct SafeToSpendSmall: View {
    var snapshot: WidgetSnapshot?
    var date = Date.now

    var body: some View {
        if let snapshot, date < snapshot.monthEnd {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Text(snapshot.title).font(.caption.weight(.semibold)).foregroundStyle(WidgetLook.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    AddCircle(size: 30)
                }
                Spacer(minLength: 0)
                Text(snapshot.amount)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .privacySensitive()
                if let spent = snapshot.spent {
                    SpentBar(spent: spent, color: WidgetLook.color(snapshot.mood))
                    Text(snapshot.status).font(.caption2.weight(.semibold)).foregroundStyle(WidgetLook.color(snapshot.mood))
                } else {
                    Text(snapshot.month).font(.caption2).foregroundStyle(WidgetLook.secondary)
                }
            }
            .foregroundStyle(.white)
        } else {
            OpenTides(isOld: snapshot != nil)
        }
    }
}

/// Safe to spend with the next bills beside it.
struct SafeToSpendMedium: View {
    var snapshot: WidgetSnapshot?
    var date = Date.now

    var body: some View {
        if let snapshot, date < snapshot.monthEnd {
            let bills = Array(snapshot.bills(from: date).prefix(3))
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.title).font(.caption.weight(.semibold)).foregroundStyle(WidgetLook.secondary)
                    Text(snapshot.amount)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .privacySensitive()
                    Spacer(minLength: 0)
                    if let spent = snapshot.spent {
                        SpentBar(spent: spent, color: WidgetLook.color(snapshot.mood))
                        Text(snapshot.status).font(.caption2.weight(.semibold)).foregroundStyle(WidgetLook.color(snapshot.mood))
                        Text(snapshot.detail).font(.caption2).foregroundStyle(WidgetLook.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .privacySensitive()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Next bills").font(.caption.weight(.semibold)).foregroundStyle(WidgetLook.secondary)
                        Spacer()
                        AddCircle(size: 30)
                    }
                    if bills.isEmpty {
                        Text("None coming up").font(.caption).foregroundStyle(WidgetLook.secondary)
                    }
                    ForEach(bills) { BillLine(bill: $0, compact: true) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
        } else {
            OpenTides(isOld: snapshot != nil)
        }
    }
}

private struct BillLine: View {
    var bill: WidgetSnapshot.Bill
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            if !compact {
                Image(systemName: bill.symbol)
                    .font(.caption)
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(0.16), in: .circle)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(bill.name).font(.caption.weight(.semibold)).lineLimit(1)
                Text(bill.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.caption2).foregroundStyle(WidgetLook.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(bill.amount).font(.caption.weight(.semibold)).monospacedDigit().privacySensitive()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The bills coming up, as many as fit.
struct UpcomingBillsList: View {
    var snapshot: WidgetSnapshot?
    var date = Date.now
    var limit: Int
    var compact = false

    var body: some View {
        if let snapshot {
            let bills = Array(snapshot.bills(from: date).prefix(limit))
            VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                Text("Coming up").font(.caption.weight(.semibold)).foregroundStyle(WidgetLook.secondary)
                if bills.isEmpty {
                    Text("No bills in sight").font(.subheadline.weight(.semibold))
                }
                ForEach(bills) { BillLine(bill: $0, compact: compact) }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            OpenTides(isOld: false)
        }
    }
}

// MARK: Lock Screen

struct SafeToSpendCircle: View {
    var snapshot: WidgetSnapshot?
    var date = Date.now

    var body: some View {
        if let snapshot, date < snapshot.monthEnd {
            Gauge(value: min(1, max(0, snapshot.spent ?? 0))) {
                Image(systemName: "drop.fill")
            } currentValueLabel: {
                Text(snapshot.amount).minimumScaleFactor(0.4).privacySensitive()
            }
            .gaugeStyle(.accessoryCircular)
            .accessibilityLabel("\(snapshot.title) \(snapshot.amount)")
        } else {
            Image(systemName: "drop.fill")
        }
    }
}

struct SafeToSpendRectangle: View {
    var snapshot: WidgetSnapshot?
    var date = Date.now

    var body: some View {
        if let snapshot, date < snapshot.monthEnd {
            VStack(alignment: .leading, spacing: 1) {
                Text(snapshot.title).font(.caption2)
                Text(snapshot.amount).font(.headline).privacySensitive()
                if let bill = snapshot.bills(from: date).first {
                    Text("\(bill.name) \(bill.date.formatted(.dateTime.day().month(.abbreviated)))").font(.caption2)
                } else if !snapshot.status.isEmpty {
                    Text(snapshot.status).font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Open Tides").font(.headline)
        }
    }
}
#endif
