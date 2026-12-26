import SwiftUI
import UniformTypeIdentifiers

/// While Tides looks for your budget in iCloud (the screen stays alive).
struct CloudWaitView: View {
    let launcher: Launcher

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Looking for your budget in iCloud…")
                .foregroundStyle(TidePalette.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tideBackground(.calm)
        .task { await launcher.waitForCloud() }
    }
}

/// Shown instead of your budget when it can't be opened: what happened, and
/// what you can do. Nothing here deletes anything.
struct StartProblemView: View {
    let launcher: Launcher
    let problem: StartProblem

    @State private var choosesBackup = false
    @State private var confirmsDownload = false
    @State private var confirmsOwn = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: symbol)
                    .font(.system(size: 44))
                    .foregroundStyle(TidePalette.accent(for: .calm))
                    .accessibilityHidden(true)
                Text(title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                Text(message)
                    .foregroundStyle(TidePalette.secondaryText)
                    .multilineTextAlignment(.center)
                VStack(spacing: 12) { actions }
                    .controlSize(.large)
                    .padding(.top, 8)
                if let detail {
                    Text(detail)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                        .padding(.top, 12)
                }
            }
            .padding(28)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        }
        .tideBackground(.calm)
        .sheet(isPresented: $choosesBackup) { backupList }
        .confirmationDialog("Download your budget from iCloud again?", isPresented: $confirmsDownload, titleVisibility: .visible) {
            Button("Download again") { attempt { try launcher.downloadAgain() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The files on this device are kept under another name. Changes that hadn't reached iCloud yet stay only in those.")
        }
        .confirmationDialog(ownTitle, isPresented: $confirmsOwn, titleVisibility: .visible) {
            Button("Start on this device") {
                if problem == .sharedMissing { launcher.useOwnBudget() } else { launcher.stopWaiting() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(problem == .sharedMissing
                 ? "To use the shared budget again, open your partner's invitation link once more."
                 : "If your budget turns out to be in iCloud after all, you'll have two. Tides never merges them without you.")
        }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button { launcher.tryAgain() } label: { wide(tryAgainTitle) }
            .buttonStyle(.glassProminent)
        switch problem {
        case .upgrade, .open:
            if ICloudSync.isOn {
                Button { confirmsDownload = true } label: { wide("Download from iCloud again…") }
                    .buttonStyle(.glass)
            } else {
                Button { choosesBackup = true } label: { wide("Restore a backup…") }
                    .buttonStyle(.glass)
            }
        case .sharedMissing, .cloudSilent:
            Button { confirmsOwn = true } label: { wide("Use a budget of my own…") }
                .buttonStyle(.glass)
        case .cloudFailed:
            Button { launcher.continueWithoutICloud() } label: { wide("Continue without iCloud") }
                .buttonStyle(.glass)
        case .locked, .newerVersion:
            EmptyView()
        }
    }

    private func wide(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity).contentShape(.rect)
    }

    private var backupList: some View {
        NavigationStack {
            BackupPicker { url in
                choosesBackup = false
                attempt { try launcher.restore(from: url) }
            }
        }
        .tideSheetSize()
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { failure = error.localizedDescription }
    }

    // MARK: Words

    private var symbol: String {
        switch problem {
        case .locked: "lock.fill"
        case .newerVersion: "arrow.down.app"
        case .upgrade, .open: "externaldrive.badge.exclamationmark"
        case .sharedMissing: "person.2.slash"
        case .cloudSilent, .cloudFailed: "icloud.slash"
        }
    }

    private var title: String {
        switch problem {
        case .locked: "Your budget is locked"
        case .newerVersion: "Update Tides"
        case .upgrade: "Your data couldn't be updated"
        case .open: "Your data couldn't be opened"
        case .sharedMissing: "The shared budget isn't here yet"
        case .cloudSilent: "iCloud hasn't answered"
        case .cloudFailed: "iCloud couldn't start"
        }
    }

    private var message: String {
        switch problem {
        case .locked: "It opens as soon as this device is unlocked."
        case .newerVersion: "This data was made by a newer version of Tides. Install the latest version to open it; nothing is lost."
        case .upgrade, .open:
            "Nothing was deleted. Try again first; restarting the device can help, too. "
                + (ICloudSync.isOn ? "If it keeps failing, your budget can be downloaded from iCloud again."
                                   : "If it keeps failing, restore one of your backups. The damaged files are kept.")
        case .sharedMissing: "Downloading it the first time can take a few minutes. If your partner stopped sharing it, you can go back to a budget of your own."
        case .cloudSilent: "Tides doesn't know yet whether your budget is in iCloud. Check your internet connection and that you're signed in to iCloud."
        case .cloudFailed: "Sync is on, but there's no budget on this device yet and iCloud couldn't start."
        }
    }

    private var tryAgainTitle: String {
        switch problem {
        case .sharedMissing, .cloudSilent: "Keep looking"
        default: "Try again"
        }
    }

    private var ownTitle: String {
        problem == .sharedMissing ? "Stop using the shared budget?" : "Start without looking further?"
    }

    private var detail: String? {
        switch problem {
        case .upgrade(let text), .open(let text), .cloudFailed(let text): text
        default: nil
        }
    }
}

/// The backups on this device, or one from Files. Tells which was picked
/// after you confirm it.
struct BackupPicker: View {
    var choose: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []
    @State private var importing = false
    @State private var chosen: SharedFile?

    var body: some View {
        TideForm {
            Section {
                if files.isEmpty { Text("No saved backups on this device.").foregroundStyle(TidePalette.secondaryText) }
                ForEach(files, id: \.self) { url in
                    Button { chosen = SharedFile(url: url) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AutoBackup.modified(url).formatted(date: .complete, time: .shortened))
                            Text(url.deletingPathExtension().lastPathComponent)
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Saved backups")
            }
            Section {
                Button("Choose a file…", systemImage: "folder") { importing = true }
            }
        }
        .navigationTitle("Restore a backup")
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark") { dismiss() }
            }
        }
        .onAppear { files = AutoBackup.files() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
            if case .success(let url) = result { chosen = SharedFile(url: url) }
        }
        .confirmationDialog("Restore this backup?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                            titleVisibility: .visible, presenting: chosen) { file in
            Button("Restore") { choose(file.url) }
            Button("Cancel", role: .cancel) {}
        } message: { file in
            Text(file.url.lastPathComponent)
        }
    }
}
