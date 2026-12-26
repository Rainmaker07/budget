import SwiftUI
import TideKit

/// Swipe left for the next month, right for the one before. `latest` stops
/// at a month (Home stops at the current one; Plan can plan ahead).
private struct MonthSwipe: ViewModifier {
    var latest: MonthKey?
    @Environment(AppModel.self) private var model
    @State private var blocked = 0

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard abs(dx) > 50, abs(dx) > abs(dy) * 1.6 else { return }
                        guard let target = MonthSwipeRule.target(from: model.month, swipe: dx, latest: latest) else {
                            blocked += 1
                            return
                        }
                        withTideAnimation(.snappy) { model.month = target }
                    }
            )
            .sensoryFeedback(.selection, trigger: model.month)
            .sensoryFeedback(.warning, trigger: blocked)
    }
}

/// Which month a swipe goes to (nil = past the last month allowed).
enum MonthSwipeRule {
    static func target(from month: MonthKey, swipe dx: CGFloat, latest: MonthKey?) -> MonthKey? {
        let target = dx < 0 ? month.next : month.previous
        if let latest, target > latest { return nil }
        return target
    }
}

extension View {
    func monthSwipe(latest: MonthKey? = nil) -> some View {
        modifier(MonthSwipe(latest: latest))
    }
}
