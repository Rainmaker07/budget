import SwiftUI
import UniformTypeIdentifiers

/// Settings ▸ Loyalty cards ▸ Apple Wallet: the pieces of a paid Apple
/// Developer account that let Tide sign passes. Everything stays on this
/// device (the .p12 and its password in the Keychain).
struct WalletSetupScreen: View {
    @State private var passTypeID = WalletSetup.savedPassTypeID
    @State private var teamID = WalletSetup.savedTeamID
    @State private var password = ""
    @State private var pendingP12: Data?
    @State private var picking: Picking?
    @State private var message: String?
    @State private var refresh = 0

    private enum Picking: Identifiable {
        case p12, wwdr
        var id: Int { self == .p12 ? 0 : 1 }
    }

    var body: some View {
        Form {
            Section {
                Text("Adding a card to Apple Wallet needs a pass signed with your Pass Type ID certificate, which comes with a paid Apple Developer account. Without it, cards are shown inside Tides.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Identifiers") {
                TextField("Pass Type ID (pass.com.you.cards)", text: $passTypeID)
                    .tideCapitalization(.never)
                TextField("Team ID (10 characters)", text: $teamID)
                    .tideCapitalization(.never)
            }
            Section {
                SecureField("Password of the .p12 file", text: $password)
                Button(WalletSetup.hasCertificate ? "Replace the Pass Type ID certificate (.p12)" : "Choose the Pass Type ID certificate (.p12)") {
                    picking = .p12
                }
                Button(WalletSetup.hasWWDR ? "Replace the Apple WWDR certificate (.cer)" : "Choose the Apple WWDR certificate (.cer)") {
                    picking = .wwdr
                }
            } header: {
                Text("Certificates")
            } footer: {
                Text("Export the Pass Type ID certificate with its private key from Keychain Access as .p12. The WWDR (Worldwide Developer Relations) certificate is the .cer Apple lists under Certificates on developer.apple.com.")
            }
            Section {
                Label(WalletSetup.current != nil ? "Ready: cards can be added to Wallet." : "Not ready yet.",
                      systemImage: WalletSetup.current != nil ? "checkmark.circle.fill" : "circle.dashed")
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                Button("Remove everything", role: .destructive) {
                    WalletSetup.reset()
                    passTypeID = ""; teamID = ""; password = ""
                    refresh += 1
                }
            } footer: {
                Text("This part could not be tried with a real certificate when it was built. If Wallet refuses a pass, the error shows here.")
            }
        }
        .id(refresh)
        .navigationTitle("Apple Wallet")
        .inlineTitle()
        .onChange(of: passTypeID) { WalletSetup.save(passTypeID: passTypeID, teamID: teamID) }
        .onChange(of: teamID) { WalletSetup.save(passTypeID: passTypeID, teamID: teamID) }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                      allowedContentTypes: [.data]) { result in
            let kind = picking
            picking = nil
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = "That file couldn't be read."; return }
            do {
                if kind == .p12 {
                    try WalletSetup.importIdentity(data, password: password)
                    message = "Certificate saved."
                } else {
                    try WalletSetup.importWWDR(data)
                    message = "WWDR certificate saved."
                }
            } catch {
                message = error.localizedDescription
            }
            refresh += 1
        }
    }
}
