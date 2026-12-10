#if os(macOS)
import AppKit
import SwiftUI

/// Times switching between the Mac tabs: how long the main thread stalls at
/// each switch. A background timer pings the main thread every 5 ms; the
/// slowest answer after a switch is the longest freeze you would see.
///
/// Help ▸ Measure Tab Switching runs it on your Mac and shows the result;
/// `-benchmark YES` runs it on CI and logs "TABTIMING …" lines.
@MainActor
enum MacBenchmark {
    private static var pings: [(sent: Date, latency: Double)] = []
    private static var timer: DispatchSourceTimer?
    private(set) static var isRunning = false

    struct Result {
        var tabs: [(tab: AppTab, freeze: Double, blocked: Double)]
        var cpuPerSwitch: Double

        var averageFreeze: Double {
            tabs.isEmpty ? 0 : tabs.map(\.freeze).reduce(0, +) / Double(tabs.count)
        }

        /// The text shown after Help ▸ Measure Tab Switching.
        var summary: String {
            var lines = tabs.map { "\($0.tab.title): \(Int($0.freeze.rounded())) ms" }
            lines.append("Average: \(Int(averageFreeze.rounded())) ms")
            lines.append("")
            lines.append("The longest pause after switching to each tab, averaged over three rounds (the first round, which opens each tab, isn't counted).")
            return lines.joined(separator: "\n")
        }
    }

    private static func log(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    /// CI: waits for the first screen, measures, logs.
    static func runOnCI(_ model: AppModel) async {
        guard let result = await measure(model, settle: .seconds(6), perSwitch: 1.5, logs: true) else { return }
        for row in result.tabs {
            log("TABTIMING summary \(row.tab.rawValue): average longest freeze \(Int(row.freeze)) ms, blocked \(Int(row.blocked)) ms")
        }
        let blocked = result.tabs.map(\.blocked).reduce(0, +) / Double(max(1, result.tabs.count))
        log("TABTIMING summary ALL: average longest freeze \(Int(result.averageFreeze)) ms, blocked \(Int(blocked)) ms, CPU \(Int(result.cpuPerSwitch)) ms per switch")
        log("TABTIMING done")
    }

    /// Help ▸ Measure Tab Switching: about 25 seconds, then an alert with the result.
    static func runInteractively(_ model: AppModel) async {
        let start = model.selectedTab
        guard let result = await measure(model, settle: .seconds(1), perSwitch: 1.2, logs: false) else { return }
        model.selectedTab = start
        model.notice = "Tab switching on this Mac\n\n" + result.summary
    }

    private static func measure(_ model: AppModel, settle: Duration, perSwitch: Double, logs: Bool) async -> Result? {
        guard !isRunning else { return nil }
        isRunning = true
        defer {
            isRunning = false
            timer?.cancel()
            timer = nil
            pings = []
        }
        startPinging()
        try? await Task.sleep(for: settle)
        // `-benchTabs plan,home` (CI): only those tabs, to profile one of them.
        let tabs: [AppTab] = UserDefaults.standard.string(forKey: "benchTabs")
            .map { $0.split(separator: ",").compactMap { AppTab(rawValue: String($0)) } }
            .flatMap { $0.isEmpty ? nil : $0 } ?? [.activity, .plan, .wealth, .reports, .home]
        var worstByTab: [AppTab: [Double]] = [:]
        var stalledByTab: [AppTab: [Double]] = [:]
        var cpuAtRound2 = 0.0
        for round in 1...4 {
            if round == 2 { cpuAtRound2 = cpuMilliseconds() }
            for tab in tabs {
                let mark = Date.now
                model.selectedTab = tab
                try? await Task.sleep(for: .seconds(perSwitch))
                let window = pings.filter { $0.sent >= mark && $0.sent < mark.addingTimeInterval(perSwitch) }
                let worst = window.map(\.latency).max() ?? 0
                let stalled = window.map(\.latency).filter { $0 > 16 }.reduce(0, +)
                worstByTab[tab, default: []].append(worst)
                stalledByTab[tab, default: []].append(stalled)
                if logs {
                    log("TABTIMING round \(round) -> \(tab.rawValue): longest freeze \(Int(worst)) ms, total over 16 ms: \(Int(stalled)) ms")
                }
            }
        }
        func average(_ values: [Double]?) -> Double {
            let values = (values ?? []).dropFirst() // the first round opens each tab
            return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }
        let rows = tabs.map { (tab: $0, freeze: average(worstByTab[$0]), blocked: average(stalledByTab[$0])) }
        let cpuPerSwitch = (cpuMilliseconds() - cpuAtRound2) / Double(3 * tabs.count)
        return Result(tabs: rows, cpuPerSwitch: cpuPerSwitch)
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
        pings = []
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        source.schedule(deadline: .now(), repeating: .milliseconds(5))
        source.setEventHandler {
            let sent = Date.now
            DispatchQueue.main.async {
                let latency = Date.now.timeIntervalSince(sent) * 1000
                MainActor.assumeIsolated {
                    if timer != nil { pings.append((sent, latency)) }
                }
            }
        }
        source.resume()
        timer = source
    }
}
#endif
