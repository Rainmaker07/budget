import CoreData
import SwiftUI
import TideKit

/// Adds a trip or edits one: name (automatic unless you change it), dates,
/// countries and whether spending at home during it counts.
struct TripEditorView: View {
    /// nil = a new trip.
    var trip: PlannedTrip?
    var onSave: (String) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var start = Date.now
    @State private var end = Date.now
    @State private var countries: [String] = []
    @State private var includesHome = false
    @State private var choosingCountry = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField(TripPlanner.autoName(countries), text: $name)
                        .font(.title3.weight(.semibold))
                } footer: {
                    Text("Leave empty to name it after its countries.")
                }
                Section {
                    DatePicker("From", selection: $start, displayedComponents: .date)
                    DatePicker("To", selection: $end, in: start..., displayedComponents: .date)
                }
                Section {
                    ForEach(countries, id: \.self) { code in
                        Text("\(Country.flag(code)) \(Country.name(code))")
                    }
                    .onDelete { countries.remove(atOffsets: $0) }
                    Button("Add country", systemImage: "plus") { choosingCountry = true }
                } header: {
                    Text("Countries")
                } footer: {
                    Text("Spending abroad on these dates joins the trip automatically, also in countries not listed.")
                }
                Section {
                    Toggle("Include spending at home during the trip", isOn: $includesHome)
                } footer: {
                    Text("E.g. a weekend trip within \(Country.name(model.household.home)). Flights or hotels booked earlier can be added from the trip page.")
                }
            }
            .navigationTitle(trip == nil ? "New trip" : "Edit trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(countries.isEmpty && !includesHome && name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $choosingCountry) {
                CountryPicker(selection: Binding(get: { countries.last ?? model.household.home }, set: { code in
                    if !countries.contains(code) { countries.append(code) }
                }), home: model.household.home)
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let trip {
                    name = trip.customName ?? ""
                    start = trip.start
                    end = trip.end
                    countries = trip.countries
                    includesHome = trip.includesHome
                }
            }
        }
    }

    private func save() {
        let id: String
        if let trip {
            let plan = TripStore.plan(model.household, context: context)
            id = TripStore.update(trip, name: name, start: start, end: end, countries: countries, includesHome: includesHome,
                                  plan: plan, household: model.household, context: context)
        } else {
            id = TripStore.add(name: name, start: start, end: end, countries: countries, includesHome: includesHome,
                               household: model.household, context: context)
        }
        onSave(id)
        dismiss()
    }
}

/// Picks transactions to add to a trip: bookings first (travel categories,
/// airlines, hotels, the trip's currency), from six months before.
struct TripBookingsPicker: View {
    var trip: PlannedTrip
    var onSave: (String) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var chosen = Set<NSManagedObjectID>()
    @State private var plan: TripStore.Plan?

    var body: some View {
        NavigationStack {
            Group {
                if let plan {
                    let candidates = Array(TripStore.candidates(for: trip, plan: plan, search: search).prefix(300))
                    let currencies = Set(trip.countries.compactMap { TripStore.localCurrency(for: $0)?.rawValue })
                    let likely = candidates.filter { TripStore.score($0, currencies: currencies) > 0 }
                    let others = candidates.filter { TripStore.score($0, currencies: currencies) == 0 }
                    TideList {
                        if candidates.isEmpty {
                            Text("No transactions from the six months before this trip that aren't on a trip already.")
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                        if !likely.isEmpty {
                            Section("Suggested") { ForEach(likely, id: \.objectID) { row($0) } }
                        }
                        if !others.isEmpty {
                            Section("Other spending") { ForEach(others, id: \.objectID) { row($0) } }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .searchable(text: $search, prompt: "Search places or categories")
            .navigationTitle("Add to \(trip.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") {
                        guard let plan else { return }
                        let entries = plan.entries.values.filter { chosen.contains($0.objectID) }
                        onSave(TripStore.addBookings(entries, to: trip, plan: plan, household: model.household, context: context))
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .task { plan = TripStore.plan(model.household, context: context) }
        }
    }

    private func row(_ entry: LedgerEntry) -> some View {
        Button {
            if chosen.contains(entry.objectID) { chosen.remove(entry.objectID) } else { chosen.insert(entry.objectID) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: chosen.contains(entry.objectID) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(chosen.contains(entry.objectID) ? AnyShapeStyle(.tint) : AnyShapeStyle(TidePalette.secondaryText))
                EntryRow(entry: entry)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Splits a trip in two at a day.
struct TripSplitSheet: View {
    var trip: PlannedTrip
    var onSave: (String) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date.now

    private var range: ClosedRange<Date> {
        let calendar = Calendar.current
        let first = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: trip.start)) ?? trip.start
        return first...max(first, calendar.startOfDay(for: trip.end))
    }

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    DatePicker("Second trip starts", selection: $day, in: range, displayedComponents: .date)
                } footer: {
                    Text("\(trip.name) becomes two trips: until the day before, and from this day. Each keeps the countries spent in during it.")
                }
            }
            .navigationTitle("Split trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Split", systemImage: "scissors") {
                        let plan = TripStore.plan(model.household, context: context)
                        if let ids = TripStore.split(trip, at: day, plan: plan, household: model.household, context: context) {
                            onSave(ids.0)
                        }
                        dismiss()
                    }
                }
            }
            .onAppear { day = range.lowerBound }
        }
        .presentationDetents([.medium])
    }
}

/// Trips you hid, to show again.
struct HiddenTripsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let _ = model.dataVersion
        let plan = TripStore.plan(model.household, context: context)
        TideList {
            if plan.hidden.isEmpty {
                Text("No hidden trips.").foregroundStyle(TidePalette.secondaryText)
            }
            ForEach(plan.hidden) { trip in
                HStack {
                    TripRow(trip: trip)
                    Button("Show") {
                        TripStore.setHidden(false, trip, plan: plan, household: model.household, context: context)
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .navigationTitle("Hidden trips")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Puts a transaction on a trip (e.g. a flight booked weeks before) or takes it off.
struct TripAssignSheet: View {
    @ObservedObject var entry: LedgerEntry
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var plan: TripStore.Plan?

    var body: some View {
        NavigationStack {
            Group {
                if let plan {
                    let current = TripStore.trip(containing: entry, plan: plan)
                    TideList {
                        if entry.trip != nil {
                            Section {
                                Button("Remove from trip", systemImage: "minus.circle", role: .destructive) {
                                    TripStore.removeBooking(entry, context: context)
                                    dismiss()
                                }
                            }
                        } else if let current {
                            Section {
                                Text("On \(current.name) because it was spent there during the trip.")
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                        Section("Trips") {
                            ForEach(plan.visible) { trip in
                                Button {
                                    TripStore.addBookings([entry], to: trip, plan: plan, household: model.household, context: context)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 0) {
                                        TripRow(trip: trip)
                                        if trip.id == current?.id {
                                            Image(systemName: "checkmark").foregroundStyle(.tint)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .task { plan = TripStore.plan(model.household, context: context) }
        }
    }
}
