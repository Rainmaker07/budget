import SwiftUI
import TideKit

/// Date, who paid, accounts, pockets, country, points, note and tags.
extension EntryEditorView {
    /// Date, who paid, account, country as compact glass chips, plus a note.
    var details: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .padding(2)
                    .background(isRememberedDate ? TidePalette.accent(for: .watch).opacity(0.35) : .clear, in: .capsule)
                if !Calendar.current.isDateInToday(date) {
                    Button("Today") {
                        date = .now
                        rememberedDate = nil
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isRememberedDate {
                Label("Same date as your last entry", systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Wrapping lines, not a sideways scroller: every chip (To pocket
            // too) stays in view, also in the Mac's narrower editor window.
            ChipFlow(spacing: 8) {
                    Menu {
                        ForEach(household.memberList, id: \.objectID) { member in
                            Button(member.displayName) {
                                payer = member
                                otherPayer = nil
                                lastPayerURI = member.objectID.uriRepresentation().absoluteString
                            }
                        }
                        if kind == .transfer {
                            Button("No one (from the account)", systemImage: "building.columns") {
                                payer = nil
                                otherPayer = nil
                            }
                        }
                        Section("Someone else") {
                            ForEach(OtherPayerStore.names(household), id: \.self) { name in
                                Button(name, systemImage: "gift") { otherPayer = name }
                            }
                            Button("Add name…", systemImage: "person.badge.plus") { addingOtherPayer = true }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if let otherPayer {
                                Image(systemName: "gift.fill").foregroundStyle(TidePalette.accent(for: .calm))
                                Text(kind == .transfer ? "From \(otherPayer)" : otherPayer).lineLimit(1)
                            } else {
                                MemberAvatar(member: payer, size: 20)
                                Text(payer?.displayName ?? (kind == .transfer ? "No one" : "Who paid"))
                                    .lineLimit(1)
                            }
                        }
                        .detailChip()
                    }
                    .accessibilityLabel("Paid by \(otherPayer ?? payer?.displayName ?? "nobody")")

                    if otherPayer == nil {
                    Menu {
                        ForEach(RecentAccounts.sorted(spendingAccounts), id: \.objectID) { option in
                            Button(option.shortLabel, systemImage: option.symbol) {
                                account = option
                                accountChosenByUser = true
                            }
                        }
                        if !hasCash {
                            Divider()
                            Button("Add cash…", systemImage: "banknote") { addingCash = .from }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: account?.symbol ?? "building.columns")
                                .foregroundStyle(account?.color ?? .secondary)
                            Text(account?.shortLabel ?? "Account")
                                .lineLimit(1)
                        }
                        .detailChip()
                    }
                    .accessibilityLabel("\(kind == .transfer ? "From" : "Account") \(account?.shortLabel ?? "none")")
                    PocketChip(account: account, selection: $pocket, title: kind == .transfer ? "From pocket" : "Pocket")
                    }

                    if kind == .transfer {
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(TidePalette.secondaryText)
                        Menu {
                            ForEach(RecentAccounts.sorted(household.accountList.filter { $0 != account && $0.kind.hasOwnBalance }), id: \.objectID) { option in
                                Button(option.shortLabel, systemImage: option.symbol) { toAccount = option }
                            }
                            if !hasCash {
                                Divider()
                                Button("Add cash…", systemImage: "banknote") { addingCash = .to }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: toAccount?.symbol ?? "tray.and.arrow.down")
                                    .foregroundStyle(toAccount?.color ?? .secondary)
                                Text(toAccount?.shortLabel ?? "To account")
                                    .lineLimit(1)
                            }
                            .detailChip()
                        }
                        .accessibilityLabel("To \(toAccount?.shortLabel ?? "none")")
                        PocketChip(account: toAccount, selection: $toPocket, title: "To pocket")
                    }

                    Button {
                        showsCountryPicker = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(Country.flag(country))
                            Text(country)
                        }
                        .detailChip()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Country \(Country.name(country))")

                    if kind == .expense, account?.balanceAccount.collectsPoints == true {
                        Button {
                            pointsText = RevPoints.editText(points ?? suggestedPoints)
                            editingPoints = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkle")
                                Text("\(RevPoints.format(points ?? suggestedPoints)) RevPoints")
                                    .lineLimit(1)
                            }
                            .detailChip()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("RevPoints")
                    }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Image(systemName: "text.alignleft")
                    .foregroundStyle(TidePalette.secondaryText)
                    .frame(width: 28)
                TextField("Note (optional)", text: $note, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focusedField, equals: .note)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))

            EntryTagsRow(selection: $tags)
        }
    }

    var isRememberedDate: Bool {
        rememberedDate.map { $0 == date } ?? false
    }
}
