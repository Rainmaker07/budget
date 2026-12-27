import SwiftUI
import TideKit

/// The first screen on a device without a budget: start one, or bring the
/// one you already have.
struct WelcomeView: View {
    let launcher: Launcher
    @State private var startsNew = false
    @State private var choosesBackup = false
    @State private var showsInvitation = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                VStack(spacing: 10) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(TidePalette.calm.gradient)
                        .accessibilityHidden(true)
                    Text("Welcome to Tides")
                        .font(.largeTitle.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("One budget for the two of you: what's safe to spend, where it went, and what you're building up.")
                        .foregroundStyle(TidePalette.secondaryText)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: 12) {
                    choice("Start a new budget", "Set up names, accounts and budgets in a few steps.", "sparkles") { startsNew = true }
                    if !ICloudSync.activeThisLaunch {
                        choice("My budget is in iCloud", "You already use Tides on another device with iCloud sync on.", "icloud.fill") {
                            launcher.lookInICloud()
                        }
                    }
                    choice("My partner invited me", "Join the budget they shared with you.", "person.2.fill") { showsInvitation = true }
                    choice("Restore a backup", "From this device, Files or iCloud Drive.", "clock.arrow.circlepath") { choosesBackup = true }
                }
                if ICloudSync.activeThisLaunch {
                    VStack(spacing: 6) {
                        Text("Already use Tides? Leave this screen open: your budget opens by itself when iCloud delivers it.")
                        if let error = ICloudStatus.shared.lastError ?? ICloudStatus.shared.startupError {
                            Text(error).foregroundStyle(.orange).textSelection(.enabled)
                        }
                    }
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                }
                Text("Your data stays on your devices and in your own iCloud. There is no Tides account.")
                    .font(.footnote)
                    .foregroundStyle(TidePalette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.top, 36)
        }
        .tideBackground(.calm)
        .confirmationDialog("Keep your budget in iCloud?", isPresented: $startsNew, titleVisibility: .visible) {
            if ICloudSync.activeThisLaunch {
                Button("Start") { launcher.startNewBudget() }
            } else {
                Button("Use iCloud") { launcher.startNewBudgetInICloud() }
                Button("Only on this device") { launcher.startNewBudget() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("iCloud keeps your own devices in step and is needed to share the budget with a partner. You can turn it on later, too.")
        }
        .alert("Open your partner's link", isPresented: $showsInvitation) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your partner sends it from Settings ▸ Data & iCloud ▸ iCloud sync ▸ Invite your partner. Open it on this device (in Messages or Mail) and Tides shows the shared budget.")
        }
        .sheet(isPresented: $choosesBackup) {
            NavigationStack {
                BackupPicker { url in
                    choosesBackup = false
                    do { try launcher.restore(from: url) } catch { failure = error.localizedDescription }
                }
            }
            .tideSheetSize()
        }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func choice(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconBadge(systemName: symbol, color: TidePalette.calm, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(TidePalette.secondaryText)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect(cornerRadius: 24))
            .tideCard(cornerRadius: 24, interactive: true)
        }
        .buttonStyle(.plain)
    }
}
