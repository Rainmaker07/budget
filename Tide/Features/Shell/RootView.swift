import SwiftUI
import TideKit

enum AppTab: String, CaseIterable, Hashable {
    case home, activity, plan, wealth, reports
}

/// The five-tab shell with a small floating "＋ Add" pill above the tab bar's
/// right end. The pill shrinks to "＋" while you scroll and morphs into the
/// Quick Add sheet.
struct RootView: View {
    /// Room under scrolling content so the last row clears the pill.
    static let pillClearance: CGFloat = 64

    @Environment(AppModel.self) private var model
    @State private var showsQuickAdd = false
    @Namespace private var namespace

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            Tab("Home", systemImage: "drop.fill", value: AppTab.home) {
                HomeView().tabContent()
            }
            Tab("Activity", systemImage: "list.bullet.rectangle.fill", value: AppTab.activity) {
                ActivityView().tabContent()
            }
            Tab("Plan", systemImage: "chart.pie.fill", value: AppTab.plan) {
                PlanView().tabContent()
            }
            Tab("Wealth", systemImage: "building.columns.fill", value: AppTab.wealth) {
                WealthView().tabContent()
            }
            Tab("Reports", systemImage: "chart.xyaxis.line", value: AppTab.reports) {
                ReportsView().tabContent()
            }
        }
        .tint(TidePalette.accent(for: model.snapshot.summary.health))
        .tabBarMinimizeBehavior(.never)
        .overlay(alignment: .bottomTrailing) {
            if !model.isSelecting {
                AddPill(compact: model.isScrolling) { showsQuickAdd = true }
                    .matchedTransitionSource(id: "quickAdd", in: namespace)
                    .padding(.trailing, 18)
                    .padding(.bottom, 66)
            }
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

/// The floating "＋ Add" glass pill.
struct AddPill: View {
    var compact: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.headline.weight(.bold))
                if !compact {
                    Text("Add")
                        .font(.headline)
                        .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                }
            }
            .padding(.horizontal, compact ? 13 : 16)
            .frame(height: 44)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(TidePalette.accent(for: .calm).opacity(0.35)).interactive(), in: .capsule)
        .animation(.snappy, value: compact)
        .accessibilityLabel("Add transaction")
    }
}

private extension View {
    /// Room for the pill and reporting scroll state to shrink it.
    func tabContent() -> some View {
        modifier(TabContentModifier())
    }
}

private struct TabContentModifier: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, RootView.pillClearance, for: .scrollContent)
            .onScrollPhaseChange { _, phase in
                let scrolling = phase == .interacting || phase == .decelerating || phase == .tracking
                if model.isScrolling != scrolling { model.isScrolling = scrolling }
            }
    }
}

#Preview {
    RootView()
        .environment(AppModel(context: PersistenceController.preview.viewContext))
        .environment(\.managedObjectContext, PersistenceController.preview.viewContext)
}
