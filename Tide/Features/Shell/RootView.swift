import SwiftUI
import TideKit

enum AppTab: String, CaseIterable, Hashable {
    case home, activity, plan, wealth, reports
}

/// The five-tab shell. The "Add transaction" pill sits in the tab bar's
/// glass accessory slot and morphs into the Quick Add sheet.
struct RootView: View {
    /// Room under scrolling content for the "Add transaction" bar, which iOS
    /// doesn't count as part of the tab bar's safe area.
    static let accessoryClearance: CGFloat = 76

    @Environment(AppModel.self) private var model
    @State private var showsQuickAdd = false
    @Namespace private var namespace

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            Tab("Home", systemImage: "drop.fill", value: AppTab.home) {
                HomeView()
                    .contentMargins(.bottom, RootView.accessoryClearance, for: .scrollContent)
            }
            Tab("Activity", systemImage: "list.bullet.rectangle.fill", value: AppTab.activity) {
                ActivityView()
                    .contentMargins(.bottom, RootView.accessoryClearance, for: .scrollContent)
            }
            Tab("Plan", systemImage: "chart.pie.fill", value: AppTab.plan) {
                PlanView()
                    .contentMargins(.bottom, RootView.accessoryClearance, for: .scrollContent)
            }
            Tab("Wealth", systemImage: "building.columns.fill", value: AppTab.wealth) {
                WealthView()
                    .contentMargins(.bottom, RootView.accessoryClearance, for: .scrollContent)
            }
            Tab("Reports", systemImage: "chart.xyaxis.line", value: AppTab.reports) {
                ComingSoonView(feature: .reports)
                    .contentMargins(.bottom, RootView.accessoryClearance, for: .scrollContent)
            }
        }
        .tint(TidePalette.accent(for: model.snapshot.summary.health))
        .tabBarMinimizeBehavior(.never)
        .tabViewBottomAccessory {
            QuickAddAccessory { showsQuickAdd = true }
                .matchedTransitionSource(id: "quickAdd", in: namespace)
        }
        .sheet(isPresented: $showsQuickAdd) {
            EntryEditorView(mode: .new)
                .navigationTransition(.zoom(sourceID: "quickAdd", in: namespace))
        }
        .task {
            if LaunchOptions.opensQuickAdd { showsQuickAdd = true }
        }
    }
}

/// The glass pill above the tab bar. Collapses to an icon when the tab bar
/// minimizes on scroll.
struct QuickAddAccessory: View {
    var action: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                if placement != .inline {
                    Text("Add transaction")
                        .font(.body.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add transaction")
    }
}

#Preview {
    RootView()
        .environment(AppModel(context: PersistenceController.preview.viewContext))
        .environment(\.managedObjectContext, PersistenceController.preview.viewContext)
}
