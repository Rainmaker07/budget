import CloudKit
import Foundation
import Testing
@testable import Tide

/// 0.8.5: iCloud errors say why.
@Suite("0.8.5")
@MainActor
struct Release085Tests {
    @Test func aPartialFailureShowsTheFirstReason() {
        let inner = NSError(domain: CKErrorDomain, code: CKError.serverRejectedRequest.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "Cannot create or modify field in production schema"])
        let outer = NSError(domain: CKErrorDomain, code: CKError.partialFailure.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "Failed to modify some records",
                                       CKPartialErrorsByItemIDKey: ["a": inner]])
        let text = ICloudSync.describe(outer)
        #expect(text.hasPrefix("Failed to modify some records"))
        #expect(text.contains("production schema"))
    }

    @Test func anErrorWithoutDetailsStaysAsItIs() {
        let error = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "Plain"])
        #expect(ICloudSync.describe(error) == "Plain")
    }
}
