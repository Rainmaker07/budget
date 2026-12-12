import SwiftUI
import TideKit

enum AppTab: String, CaseIterable, Hashable {
    case home, activity, plan, wealth, reports
}

/// The five-tab shell. Quick Add opens from the Add button on Home and
/// Activity (it sets `model.showsQuickAdd`).
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            Tab("Home", systemImage: "drop.fill", value: AppTab.home) {
                HomeView()
            }
            Tab("Activity", systemImage: "list.bullet.rectangle.fill", value: AppTab.activity) {
                ActivityView()
            }
            Tab("Plan", systemImage: "chart.pie.fill", value: AppTab.plan) {
                PlanView()
            }
            Tab("Wealth", systemImage: "building.columns.fill", value: AppTab.wealth) {
                WealthView()
            }
            Tab("Reports", systemImage: "chart.xyaxis.line", value: AppTab.reports) {
                ReportsView()
            }
        }
        .tint(TidePalette.accent(for: model.snapshot.summary.health))
        #if os(iOS)
        .tabBarMinimizeBehavior(.never)
        #endif
        .sheet(item: $model.pendingSync) { request in RestoreView(request: request) }
        .sheet(isPresented: $model.showsQuickAdd) {
            EntryEditorView(mode: .new)
        }
        .undoToast()
        .task {
            if LaunchOptions.opensQuickAdd { model.showsQuickAdd = true }
        }
        .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

/// The round "+" at the top left of Home and Activity.
struct AddButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.showsQuickAdd = true
        } label: {
            Image(systemName: "plus")
                .font(.headline.weight(.bold))
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        .tint(TidePalette.accent(for: .calm))
        .accessibilityLabel("Add transaction")
    }
}

#Preview {
    RootView()
        .environment(AppModel(context: PersistenceController.preview.viewContext))
        .environment(\.managedObjectContext, PersistenceController.preview.viewContext)
}
