import SwiftUI

/// Opens Apple's sharing sheet for the budget: inviting, or managing who has
/// access. Used in the welcome steps and in Settings ▸ iCloud sync.
struct InvitePartnerButton: View {
    let household: Household
    @State private var prepared: SharingService.Prepared?
    @State private var sharing = false
    private let service = SharingService.shared

    var body: some View {
        Button(ICloudSync.isParticipant ? "Manage sharing" : "Invite your partner…", systemImage: "person.badge.plus", action: start)
            .disabled(sharing)
            #if os(iOS)
            .sheet(isPresented: $sharing) {
                if let prepared { CloudSharingView(prepared: prepared) }
            }
            #endif
        if let message = service.message {
            Text(message).font(.footnote).foregroundStyle(.red)
        }
    }

    private func start() {
        service.message = nil
        Task {
            do {
                let result = try await SharingService.prepare(household)
                prepared = result
                #if os(iOS)
                sharing = true
                #else
                MacSharing.present(result)
                #endif
            } catch {
                service.message = "Sharing couldn't start: \(error.localizedDescription)"
            }
        }
    }
}
