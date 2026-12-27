import Foundation
import Testing
@testable import Tide

@MainActor
struct Release091Tests {
    @Test func theAppIsCalledTides() {
        // Apple has "Tides" taken as the label under the icon (error 90129),
        // so the iPhone label is "Tide". Everything inside says Tides.
        #if os(iOS)
        let label = "Tide"
        #else
        let label = "Tides"
        #endif
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == label)
        #expect(AppInfo.fullVersion.hasPrefix("Tides "))
        // What finds existing data keeps its old name.
        #expect(Bundle.main.bundleIdentifier == "app.tide.Tide")
        #expect(ICloudSync.containerID == "iCloud.app.tide.Tide.v2")
    }

    /// The empty shared download must not decide that you have no budget.
    @Test func onlyYourBudgetsDownloadCounts() {
        #expect(ICloudStatus.isBudgetStore("own", shared: "theirs", participant: false))
        #expect(!ICloudStatus.isBudgetStore("theirs", shared: "theirs", participant: false))
        #expect(ICloudStatus.isBudgetStore("theirs", shared: "theirs", participant: true))
        #expect(!ICloudStatus.isBudgetStore("own", shared: "theirs", participant: true))
        #expect(ICloudStatus.isBudgetStore("own", shared: nil, participant: false))
    }

    @Test func theMacDataFolderKeepsItsName() {
        let renamed = URL(fileURLWithPath: "/Users/a/Library/Application Support/Tides/Tide.sqlite")
        #expect(PersistenceController.keepingDataFolder(renamed).path
                == "/Users/a/Library/Application Support/Tide/Tide.sqlite")
        let other = URL(fileURLWithPath: "/Users/a/Library/Application Support/app.tide.Tide.mac/Tide.sqlite")
        #expect(PersistenceController.keepingDataFolder(other) == other)
    }
}
