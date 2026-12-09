#if os(macOS)
import AppKit
import SwiftUI

/// `-benchmark YES` (CI only): switches between the tabs a few times and
/// reports how long the main thread stalls at each switch ("TABTIMING …").
/// A background timer pings the main thread every few milliseconds; the
/// slowest answer after a switch is the longest freeze the user would see.
@MainActor
enum MacBenchmark {
    private static var pings: [(sent: Date, latency: Double)] = []
    private static var timer: DispatchSourceTimer?

    private static func log(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    static func run(_ model: AppModel) async {
        startPinging()
        try? await Task.sleep(for: .seconds(6)) // let the first screen settle
        let tabs: [AppTab] = [.activity, .plan, .wealth, .reports, .home]
        var worstByTab: [AppTab: [Double]] = [:]
        for round in 1...4 {
            for tab in tabs {
                let mark = Date.now
                model.selectedTab = tab
                try? await Task.sleep(for: .seconds(1.5))
                let window = pings.filter { $0.sent >= mark && $0.sent < mark.addingTimeInterval(1.5) }
                let worst = window.map(\.latency).max() ?? 0
                let stalled = window.map(\.latency).filter { $0 > 16 }.reduce(0, +)
                worstByTab[tab, default: []].append(worst)
                log("TABTIMING round \(round) -> \(tab.rawValue): longest freeze \(Int(worst)) ms, total over 16 ms: \(Int(stalled)) ms")
            }
        }
        for tab in tabs {
            let values = (worstByTab[tab] ?? []).dropFirst() // the first round warms up
            let average = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
            log("TABTIMING summary \(tab.rawValue): average longest freeze \(Int(average)) ms")
        }
        log("TABTIMING done")
    }

    private static func startPinging() {
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        source.schedule(deadline: .now(), repeating: .milliseconds(5))
        source.setEventHandler {
            let sent = Date.now
            DispatchQueue.main.async {
                let latency = Date.now.timeIntervalSince(sent) * 1000
                MainActor.assumeIsolated { pings.append((sent, latency)) }
            }
        }
        source.resume()
        timer = source
    }
}
#endif
