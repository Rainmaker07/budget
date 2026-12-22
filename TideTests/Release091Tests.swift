import Foundation
import Testing
@testable import Tide

@MainActor
struct Release091Tests {
    @Test func theAppIsCalledTides() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Tides")
        #expect(AppInfo.fullVersion.hasPrefix("Tides "))
        // What finds existing data keeps its old name.
        #expect(Bundle.main.bundleIdentifier == "app.tide.Tide")
        #expect(ICloudSync.containerID == "iCloud.app.tide.Tide")
    }

    @Test func theMacDataFolderKeepsItsName() {
        let renamed = URL(fileURLWithPath: "/Users/a/Library/Application Support/Tides/Tide.sqlite")
        #expect(PersistenceController.keepingDataFolder(renamed).path
                == "/Users/a/Library/Application Support/Tide/Tide.sqlite")
        let other = URL(fileURLWithPath: "/Users/a/Library/Application Support/app.tide.Tide.mac/Tide.sqlite")
        #expect(PersistenceController.keepingDataFolder(other) == other)
    }
}
