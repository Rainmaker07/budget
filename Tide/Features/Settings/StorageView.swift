import CoreData
import SwiftUI
import TideKit

/// Settings → Storage: how much space Tide's data and its cache take, and
/// clearing the cache.
struct StorageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var cacheSize: Int64 = 0
    @State private var dataSize: Int64 = 0
    @State private var confirming = false
    @State private var cleared = false

    var body: some View {
        TideForm {
            SettingsPageHeader(title: "Storage", symbol: "internaldrive", color: SettingsGroup.data.color,
                               subtitle: "What your data and its cache take.")
            Section {
                LabeledContent("Your data", value: format(dataSize))
                LabeledContent("Saved calculations", value: format(cacheSize))
                LabeledContent("Logos in memory", value: format(ImageCache.shared.approximateBytes))
            } footer: {
                Text("Saved calculations (monthly totals, investment history) make Reports, Plan and Wealth open quickly. They're rebuilt automatically whenever your data changes and are never part of backups.")
            }
            Section {
                Button("Clear cache", systemImage: "trash", role: .destructive) { confirming = true }
            } footer: {
                Text(cleared ? "Cleared. Tides rebuilds what it needs as you go."
                     : "Safe at any time: nothing of yours is deleted. The first visit to each screen afterwards is a little slower.")
            }
        }
        .settingsPageTitle("Storage")
        .onAppear(perform: measure)
        .confirmationDialog("Clear the cache?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Clear cache", role: .destructive) {
                DiskCache.clearAll()
                cleared = true
                measure()
                model.refresh()
            }
        } message: {
            Text("Your transactions, accounts and settings stay. Only saved calculations and images are removed.")
        }
    }

    private func measure() {
        cacheSize = DiskCache.size
        let urls = context.persistentStoreCoordinator?.persistentStores.compactMap(\.url) ?? []
        dataSize = urls.reduce(Int64(0)) { total, url in
            let folder = url.deletingLastPathComponent()
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            return total + files.filter { $0.lastPathComponent.hasPrefix(url.lastPathComponent) || $0.lastPathComponent.hasPrefix(".") }
                .reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
    }

    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
