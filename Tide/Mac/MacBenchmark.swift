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
        var stalledByTab: [AppTab: [Double]] = [:]
        var cpuAtRound2 = 0.0
        for round in 1...4 {
            if round == 2 { cpuAtRound2 = cpuMilliseconds() }
            for tab in tabs {
                let mark = Date.now
                model.selectedTab = tab
                try? await Task.sleep(for: .seconds(1.5))
                let window = pings.filter { $0.sent >= mark && $0.sent < mark.addingTimeInterval(1.5) }
                let worst = window.map(\.latency).max() ?? 0
                let stalled = window.map(\.latency).filter { $0 > 16 }.reduce(0, +)
                worstByTab[tab, default: []].append(worst)
                stalledByTab[tab, default: []].append(stalled)
                log("TABTIMING round \(round) -> \(tab.rawValue): longest freeze \(Int(worst)) ms, total over 16 ms: \(Int(stalled)) ms")
            }
        }
        func average(_ values: [Double]?) -> Double {
            let values = (values ?? []).dropFirst() // the first round warms up
            return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }
        var allWorst = 0.0, allStalled = 0.0
        for tab in tabs {
            let worst = average(worstByTab[tab]), stalled = average(stalledByTab[tab])
            allWorst += worst / Double(tabs.count)
            allStalled += stalled / Double(tabs.count)
            log("TABTIMING summary \(tab.rawValue): average longest freeze \(Int(worst)) ms, blocked \(Int(stalled)) ms")
        }
        let cpuPerSwitch = (cpuMilliseconds() - cpuAtRound2) / Double(3 * tabs.count)
        log("TABTIMING summary ALL: average longest freeze \(Int(allWorst)) ms, blocked \(Int(allStalled)) ms, CPU \(Int(cpuPerSwitch)) ms per switch")
        log("TABTIMING done")
    }

    /// CPU time the app has used so far (all threads): steadier than wall
    /// time on a shared CI machine.
    private static func cpuMilliseconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func ms(_ time: timeval) -> Double { Double(time.tv_sec) * 1000 + Double(time.tv_usec) / 1000 }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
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
