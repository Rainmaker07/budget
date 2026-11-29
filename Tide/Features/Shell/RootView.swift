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
        .tabBarMinimizeBehavior(.never)
        .sheet(isPresented: $model.showsQuickAdd) {
            EntryEditorView(mode: .new)
        }
        .task {
            if LaunchOptions.opensQuickAdd { model.showsQuickAdd = true }
        }
    }
}

/// "＋ Add" for the top-left of Home and Activity.
struct AddButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.showsQuickAdd = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                Text("Add")
            }
            .font(.headline)
            .padding(.horizontal, 4)
        }
        .buttonStyle(.glassProminent)
        .tint(TidePalette.accent(for: .calm))
        .accessibilityLabel("Add transaction")
    }
}

#Preview {
    RootView()
        .environment(AppModel(context: PersistenceController.preview.viewContext))
        .environment(\.managedObjectContext, PersistenceController.preview.viewContext)
}
