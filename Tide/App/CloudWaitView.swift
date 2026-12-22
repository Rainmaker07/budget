import CoreData
import SwiftUI

/// The first start of a new device with iCloud on: the screen stays alive
/// while Tide looks for your budget, instead of freezing.
struct CloudWaitView: View {
    let context: NSManagedObjectContext
    var done: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Looking for your budget in iCloud…")
                .foregroundStyle(TidePalette.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await ICloudSync.waitForBudget(in: context)
            // Leaving the screen cancels the wait: don't make a budget then.
            if !Task.isCancelled { done() }
        }
    }
}
