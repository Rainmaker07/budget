import AppIntents
import SwiftUI
import WidgetKit

/// Tide's Control Center buttons (also for the Lock Screen and the Action
/// button). Each opens the app at the right screen through a tide:// link,
/// so the extension never needs the app's data.
@main
struct TideControlsBundle: WidgetBundle {
    var body: some Widget {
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
        .description("Opens Quick Add in Tide.")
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
        .description("Scans a receipt into a new transaction in Tide.")
    }
}

struct AddTransactionIntent: AppIntent {
    static let title: LocalizedStringResource = "Add transaction"
    static let description = IntentDescription("Opens Quick Add in Tide.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "tide://add")!))
    }
}

struct ScanReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan receipt"
    static let description = IntentDescription("Opens Tide's receipt scanner.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "tide://scan")!))
    }
}
