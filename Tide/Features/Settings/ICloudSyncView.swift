import CoreData
import SwiftUI

/// Settings ▸ iCloud sync: keeps your data in step across your own devices
/// through your private iCloud. Off by default; changes apply when Tide is
/// started again.
struct ICloudSyncView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var isOn = ICloudSync.isOn
    @State private var confirming = false
    @State private var savedBackup = false
    @State private var prepared: SharingService.Prepared?
    @State private var sharing = false
    private let status = ICloudStatus.shared
    private let sharingService = SharingService.shared

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: Binding(get: { isOn }, set: { newValue in
                    if newValue { confirming = true } else { isOn = false; ICloudSync.set(false) }
                }))
            } footer: {
                Text("Keeps your budget, accounts, transactions and settings the same on your devices, through your private iCloud (nobody else can see it). Turn it on first on the device that has your data (your Mac, if that is where it is). On another device, install Tides fresh and turn it on before adding anything.")
            }

            if isOn != ICloudSync.activeThisLaunch {
                Section {
                    Label(isOn ? "Close and open Tides again to start syncing." : "Close and open Tides again to stop syncing.",
                          systemImage: "arrow.clockwise")
                }
            }

            if ICloudSync.activeThisLaunch {
                Section("Status") {
                    LabeledContent("Account", value: status.account)
                    LabeledContent("Last synced", value: status.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
                    if let error = status.lastError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            if let error = status.startupError {
                Section {
                    Text("iCloud couldn't start, so Tides is running without it: \(error)")
                        .font(.footnote)
                        .foregroundStyle(.red)
                } footer: {
                    Text("This build needs the iCloud capability and a signing team with iCloud. Your data is untouched.")
                }
            }
            if let error = status.schemaError {
                Section {
                    Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                } footer: {
                    Text("Sync itself is running. This only matters for putting the schema in Production (docs/ICLOUD.md).")
                }
            }
            if ICloudSync.activeThisLaunch {
                Section {
                    Button(ICloudSync.isParticipant ? "Manage sharing" : "Invite your partner…", systemImage: "person.badge.plus") {
                        startSharing()
                    }
                    .disabled(sharing)
                    if let message = sharingService.message {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Partner")
                } footer: {
                    Text(ICloudSync.isParticipant
                         ? "You are using a budget shared with you. Manage sharing shows who has access and lets you leave."
                         : "Your partner gets a link; when they open it in Tides, you both see and edit the same budget, with the same iCloud encryption. They need Tides installed and shouldn't add anything before joining. You can stop sharing at any time.")
                }
            }
            if sharingService.needsRestart {
                Section {
                    Label("Close and open Tides again to open the shared budget.", systemImage: "arrow.clockwise")
                        .foregroundStyle(.orange)
                }
            }
            if ICloudSync.householdCount(context) > 1 {
                Section {
                    Label("There are \(ICloudSync.householdCount(context)) budgets in this store", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } footer: {
                    Text("Two devices each started their own budget before they met. Tides shows the older one and leaves the other untouched; nothing is merged or deleted without you. To combine them, restore a backup of one of them into the other (Settings ▸ Data ▸ Restore from backup ▸ Merge), then tell me and I'll help clean up.")
                }
            }
        }
        #if os(iOS)
        .sheet(isPresented: $sharing) {
            if let prepared { CloudSharingView(prepared: prepared) }
        }
        #endif
        .navigationTitle("iCloud sync")
        .inlineTitle()
        .onAppear { status.start(); status.refreshAccount() }
        .confirmationDialog("Turn on iCloud sync?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Save a backup, then turn on") {
                _ = try? AutoBackup.save(context: context, reason: "Before iCloud sync")
                isOn = true
                ICloudSync.set(true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Tides saves a backup first. Everything on this device is then copied to your iCloud. If another device already uses Tides with its own data, turn sync on there only after deleting the app and installing it fresh, or you will get two budgets.")
        }
    }

    private func startSharing() {
        sharingService.message = nil
        Task {
            do {
                let result = try await SharingService.prepare(model.household)
                prepared = result
                #if os(iOS)
                sharing = true
                #else
                MacSharing.present(result)
                #endif
            } catch {
                sharingService.message = "Sharing couldn't start: \(error.localizedDescription)"
            }
        }
    }
}
