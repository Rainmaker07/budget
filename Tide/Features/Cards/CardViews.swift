import CoreData
import SwiftUI
import TideKit
#if os(iOS)
import PassKit
import UIKit
#endif

/// Settings ▸ Loyalty cards: shop and membership cards with their codes.
struct CardsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \LoyaltyCard.sortOrder, ascending: true)]) private var cards: FetchedResults<LoyaltyCard>
    @State private var editing: CardTarget?
    @State private var showing: LoyaltyCard?

    var body: some View {
        List {
            Section {
                ForEach(cards, id: \.objectID) { card in
                    Button { showing = card } label: {
                        CardRow(card: card).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editing = .edit(card) }
                        Button("Delete", systemImage: "trash", role: .destructive) { delete(card) }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { delete(card) }
                        Button("Edit") { editing = .edit(card) }.tint(.blue)
                    }
                }
                Button { editing = .new } label: {
                    Label("Add a card", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } footer: {
                Text("Shop and membership cards. Tap one to show its code full screen, brighter, at the till. Cards stay on this device and in your Tides backups.")
            }
            Section {
                NavigationLink {
                    WalletSetupScreen()
                } label: {
                    Label("Apple Wallet", systemImage: "wallet.pass.fill")
                }
            } footer: {
                Text("Needs a paid Apple Developer account. Until it is set up, cards are shown inside Tides.")
            }
        }
        .navigationTitle("Loyalty cards")
        .inlineTitle()
        .tideBackground(model.snapshot.summary.health)
        .scrollContentBackground(.hidden)
        .sheet(item: $editing) { CardEditorSheet(target: $0) }
        .tideFullScreenCover(isPresented: Binding(get: { showing != nil }, set: { if !$0 { showing = nil } })) {
            if let showing { CardFullScreen(card: showing) }
        }
    }

    private func delete(_ card: LoyaltyCard) {
        UndoCenter.shared.delete([card], named: "Delete Card", context: context)
    }
}

struct CardRow: View {
    @ObservedObject var card: LoyaltyCard

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "creditcard.fill")
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(card.color.gradient, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(card.displayName).font(.subheadline.weight(.semibold))
                Text(card.codeType.title).font(.caption).foregroundStyle(TidePalette.secondaryText)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
    }
}

enum CardTarget: Identifiable {
    case new
    case edit(LoyaltyCard)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let card): card.objectID.uriRepresentation().absoluteString
        }
    }
}

struct CardEditorSheet: View {
    let target: CardTarget
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var number = ""
    @State private var codeType = CardCodeType.qr
    @State private var colorName = "blue"
    @State private var note = ""

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && codeType.accepts(number.trimmingCharacters(in: .whitespaces))
            && (codeType != .ean13 || EAN13.digits(number.trimmingCharacters(in: .whitespaces)) != nil)
    }

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Name", text: $name).tideCapitalization(.words)
                    TextField("Number", text: $number)
                        .tideCapitalization(.never)
                    Picker("Code", selection: $codeType) {
                        ForEach(CardCodeType.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("Use the number as the shop prints it. If the code at the till doesn't scan, try another code type. EAN-13 needs 12 or 13 digits.")
                }
                Section("Color") { ColorSwatchPicker(selection: $colorName) }
                Section("Note") { TextField("Optional", text: $note, axis: .vertical) }
                if canSave {
                    Section("Preview") {
                        CardCodeView(type: codeType, value: number.trimmingCharacters(in: .whitespaces))
                            .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 180)
                    }
                }
            }
            .navigationTitle({ if case .new = target { "New card" } else { "Edit card" } }())
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", systemImage: "checkmark") { save() }.disabled(!canSave) }
            }
            .onAppear {
                if case .edit(let card) = target {
                    name = card.name ?? ""
                    number = card.cardNumber
                    codeType = card.codeType
                    colorName = card.colorName ?? "blue"
                    note = card.note ?? ""
                }
            }
        }
    }

    private func save() {
        switch target {
        case .new:
            LoyaltyStore.add(name: name, number: number, codeType: codeType, colorName: colorName, note: note,
                             household: model.household, context: context)
        case .edit(let card):
            card.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            card.number = number.trimmingCharacters(in: .whitespacesAndNewlines)
            card.codeType = codeType
            card.colorName = colorName
            card.note = note.isEmpty ? nil : note
            context.saveReporting()
        }
        dismiss()
    }
}

/// The code on a white card, as bright as the screen goes, for the till.
struct CardFullScreen: View {
    @ObservedObject var card: LoyaltyCard
    @Environment(\.dismiss) private var dismiss
    @State private var walletError: String?
    @State private var passData: PassFile?
    #if os(iOS)
    @State private var previousBrightness: CGFloat?
    #endif

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Spacer()
                Button("Done", systemImage: "xmark.circle.fill") { dismiss() }
                    .labelStyle(.iconOnly)
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.85))
                    .buttonStyle(.plain)
                    .contentShape(.circle)
            }
            Spacer(minLength: 0)
            Text(card.displayName).font(.title.bold()).foregroundStyle(.white)
            CardCodeView(type: card.codeType, value: card.cardNumber)
                .padding(20)
                .frame(maxWidth: 480)
                .background(Color.white, in: .rect(cornerRadius: 20))
            Text(card.cardNumber).font(.title3.monospaced()).foregroundStyle(.white).textSelection(.enabled)
            if let note = card.note { Text(note).font(.footnote).foregroundStyle(.white.opacity(0.8)) }
            Spacer(minLength: 0)
            if WalletSetup.current != nil {
                Button("Add to Apple Wallet", systemImage: "wallet.pass") { addToWallet() }
                    .buttonStyle(.borderedProminent)
                    .tint(.black)
            }
            if let walletError { Text(walletError).font(.caption).foregroundStyle(.white) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(card.color.gradient)
        #if os(iOS)
        .onAppear {
            previousBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1
        }
        .onDisappear { if let previousBrightness { UIScreen.main.brightness = previousBrightness } }
        .sheet(item: $passData) { AddPassSheet(data: $0.data) }
        #else
        .fileExporter(isPresented: Binding(get: { passData != nil }, set: { if !$0 { passData = nil } }),
                      document: passData.map { PassDocument(data: $0.data) }, contentType: .pkpass,
                      defaultFilename: card.displayName) { _ in passData = nil }
        #endif
    }

    private func addToWallet() {
        walletError = nil
        do {
            guard let info = LoyaltyStore.passInfo(for: card) else { throw WalletSetup.WalletError.notSetUp }
            passData = PassFile(data: try WalletSetup.makePass(info))
        } catch {
            walletError = error.localizedDescription
        }
    }
}

struct PassFile: Identifiable {
    let id = UUID()
    let data: Data
}

#if os(iOS)
/// Wallet's own "Add" sheet.
struct AddPassSheet: UIViewControllerRepresentable {
    let data: Data

    func makeUIViewController(context: Context) -> UIViewController {
        if let pass = try? PKPass(data: data) {
            return PKAddPassesViewController(pass: pass) ?? UIViewController()
        }
        return UIHostingController(rootView: Text("Wallet couldn't read the pass.").padding())
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
#else
import UniformTypeIdentifiers
import AppKit

extension UTType {
    static let pkpass = UTType("com.apple.pkpass") ?? .data
}

/// A .pkpass to save; opening it adds the card to Wallet.
struct PassDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.pkpass] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
#endif
