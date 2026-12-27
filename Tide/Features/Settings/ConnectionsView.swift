import SwiftUI
import TideKit

/// Settings → Connections: EODHD (investment prices) and logo.dev (brand logos).
struct ConnectionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.openURL) private var openURL

    @State private var eodhdKey = Keychain.get(.eodhd) ?? ""
    @State private var logoKey = Keychain.get(.logoDev) ?? ""
    @State private var autoLogos = LogoService.isEnabled
    @State private var eodhdResult: String?
    @State private var logoResult: String?
    @State private var working = false

    var body: some View {
        TideForm {
            SettingsPageHeader(title: "Connections", symbol: "link", color: SettingsGroup.data.color,
                               subtitle: "Keys for investment prices and brand logos.")
            Section {
                SecureField("API key", text: $eodhdKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .tideCapitalization(.never)
                    .onSubmit(saveKeys)
                Button("Test with VGVE (Xetra)", systemImage: "checkmark.circle") {
                    saveKeys()
                    working = true
                    Task {
                        eodhdResult = await MarketData.shared.test()
                        working = false
                    }
                }
                .disabled(eodhdKey.isEmpty || working)
                if let eodhdResult {
                    Text(eodhdResult).font(.footnote).foregroundStyle(TidePalette.secondaryText)
                }
                LabeledContent("Requests today", value: "\(MarketData.shared.callsToday) of \(MarketData.dailyBudget)")
                Button("Get a free key at eodhd.com", systemImage: "arrow.up.right.square") {
                    openURL(URL(string: "https://eodhd.com/register")!)
                }
            } header: {
                Text("Investment prices · EODHD")
            } footer: {
                Text("Prices are fetched twice a day on trading days: after Xetra opens (about 9:20) and after it closes (about 17:50), all holdings and metals in one request. The evening price is that day's close. The free plan allows 20 calls a day, and each ticker counts as one call; Tides uses at most 18. “Update prices” only fetches when one of those two updates is due; it never makes extra calls.")
            }

            Section {
                Toggle("Automatic logos", isOn: $autoLogos)
                    .onChange(of: autoLogos) { LogoService.isEnabled = autoLogos }
                SecureField("Publishable key (pk_…)", text: $logoKey)
                    .autocorrectionDisabled()
                    .tideCapitalization(.never)
                    .onSubmit(saveKeys)
                Button("Find logos for my places", systemImage: "sparkles") {
                    saveKeys()
                    working = true
                    Task {
                        let found = await LogoService.fillMissing(model.household, context: context, limit: 200, retryAll: true)
                        logoResult = "Found \(found) logo\(found == 1 ? "" : "s")."
                        working = false
                    }
                }
                .disabled(logoKey.isEmpty || !autoLogos || working)
                if let logoResult {
                    Text(logoResult).font(.footnote).foregroundStyle(TidePalette.secondaryText)
                }
                Button("Get a free key at logo.dev", systemImage: "arrow.up.right.square") {
                    openURL(URL(string: "https://www.logo.dev")!)
                }
            } header: {
                Text("Brand logos · logo.dev")
            } footer: {
                Text("Only a place's name (or the website you set for it) is sent to logo.dev. Logos are saved on your iPhone; your own logos always come first. Logos by Logo.dev.")
            }
        }
        .settingsPageTitle("Connections")
        .onDisappear(perform: saveKeys)
        .overlay { if working { ProgressView() } }
    }

    private func saveKeys() {
        Keychain.set(eodhdKey, for: .eodhd)
        Keychain.set(logoKey, for: .logoDev)
    }
}
