import AppIntents
import SwiftUI
import WidgetKit

/// Tide's widgets (`TideWidgets.swift`) and Control Center buttons (also for
/// the Lock Screen and the Action button). Each button opens the app at the
/// right screen; the widgets only read the figures the app leaves for them
/// (`WidgetSnapshot`), never the app's data.
@main
struct TideControlsBundle: WidgetBundle {
    var body: some Widget {
        SafeToSpendWidget()
        UpcomingBillsWidget()
        AddTransactionControl()
        ScanReceiptControl()
    }
}

struct AddTransactionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.tide.Tide.Controls.add") {
            ControlWidgetButton(action: AddTransactionIntent()) {
                // A plain "plus" fills the whole button; the circle matches the receipt symbol's size.
                Label("Add transaction", systemImage: "plus.circle")
            }
        }
        .displayName("Add transaction")
        .description("Opens Quick Add in Tides.")
    }
}

struct ScanReceiptControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.tide.Tide.Controls.scan") {
            ControlWidgetButton(action: ScanReceiptIntent()) {
                Label("Scan receipt", systemImage: "doc.text.viewfinder")
            }
        }
        .displayName("Scan receipt")
        .description("Scans a receipt into a new transaction in Tides.")
    }
}

// The intents (AddTransactionIntent, ScanReceiptIntent) live in Shared/ so the
// app has them too: they open Tide and run there.
