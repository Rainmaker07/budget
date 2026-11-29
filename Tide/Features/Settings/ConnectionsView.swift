import SwiftUI
import TideKit

/// Settings → Connections: EODHD (investment prices) and logo.dev (brand logos).
struct ConnectionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.openURL) private var openURL

    @State private var eodhdKey = Keychain.get(.eodhd) ?? ""
    @State private var logoKey = Keychain.get(.logoDev) ?? ""
    @State private var refreshMinutes = MarketData.refreshMinutes
    @State private var autoLogos = LogoService.isEnabled
    @State private var eodhdResult: String?
    @State private var logoResult: String?
    @State private var working = false

    var body: some View {
        TideForm {
            Section {
                SecureField("API key", text: $eodhdKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(saveKeys)
                Picker("Update prices every", selection: $refreshMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("Hour").tag(60)
                }
                .onChange(of: refreshMinutes) { MarketData.refreshMinutes = refreshMinutes }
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
                Text("Prices are about 15 minutes delayed and only fetched during Xetra trading hours (Mon–Fri 9:00–17:30). The free plan allows 20 requests a day; Tide uses at most 18. With 3 ETFs, hourly updates fit; 15 minutes needs a paid plan.")
            }

            Section {
                Toggle("Automatic logos", isOn: $autoLogos)
                    .onChange(of: autoLogos) { LogoService.isEnabled = autoLogos }
                SecureField("Publishable key (pk_…)", text: $logoKey)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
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
        .navigationTitle("Connections")
        .onDisappear(perform: saveKeys)
        .overlay { if working { ProgressView() } }
    }

    private func saveKeys() {
        Keychain.set(eodhdKey, for: .eodhd)
        Keychain.set(logoKey, for: .logoDev)
    }
}
