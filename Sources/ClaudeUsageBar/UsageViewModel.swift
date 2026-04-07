import Foundation
import AppKit
import Combine

@MainActor
final class UsageViewModel: ObservableObject {
    @Published var snapshot: UsageSnapshot = UsageSnapshot()
    @Published var errorMessage: String?
    @Published var lastUpdated: Date?
    @Published var isLoading: Bool = false

    /// Battery self-measurement line. The underlying stat changes extremely
    /// slowly, so it only refreshes once per hour (piggybacked onto whichever
    /// 120 s usage tick happens to cross the hour boundary — no separate timer).
    @Published var powerSummary: String = "measuring…"
    @Published var onBattery: Bool = false
    private var lastPowerSummaryUpdate: Date?
    private let powerSummaryInterval: TimeInterval = 3600  // 1 hour

    /// Called by StatusBarController to update the button title.
    var onLabelChange: ((String) -> Void)?

    private var timer: Timer?
    private let pollInterval: TimeInterval = 120
    private var sleepObservers: [NSObjectProtocol] = []

    init() {
        // Touch PowerStats so its launchDate is captured now, not lazily
        // on first popover open (which would skew the CPU/hr rate).
        _ = PowerStats.launchDate
        startPolling()
        observeSleepWake()
    }

    deinit {
        for o in sleepObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
        }
    }

    // MARK: - Public display helpers

    /// Short text shown in the menu bar, e.g. "42%" or "—".
    var shortLabel: String {
        if let p = snapshot.sessionPercent {
            return "\(Int(p.rounded()))%"
        }
        return "—"
    }

    var sessionColorName: String {
        guard let p = snapshot.sessionPercent else { return "secondary" }
        if p >= 85 { return "red" }
        if p >= 60 { return "yellow" }
        return "green"
    }

    // MARK: - Polling

    func startPolling() {
        refresh()
        timer?.invalidate()
        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // Add some tolerance so the OS can coalesce with other timers → better battery.
        t.tolerance = 15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let snap = try await UsageAPI.fetch()
                await MainActor.run {
                    self.snapshot = snap
                    self.errorMessage = nil
                    self.lastUpdated = Date()
                    self.isLoading = false
                    self.updatePowerSummary()
                    self.onLabelChange?(self.shortLabel)
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                    self.updatePowerSummary()
                    self.onLabelChange?(self.shortLabel)
                }
            }
        }
    }

    private func updatePowerSummary() {
        let now = Date()
        if let last = lastPowerSummaryUpdate,
           now.timeIntervalSince(last) < powerSummaryInterval {
            return  // Not yet time to recompute.
        }
        lastPowerSummaryUpdate = now
        powerSummary = PowerStats.summaryLine()
        onBattery = PowerStats.powerSourceLabel() == "battery"
    }

    // MARK: - Sleep/wake

    private func observeSleepWake() {
        let nc = NSWorkspace.shared.notificationCenter
        let sleep = nc.addObserver(forName: NSWorkspace.willSleepNotification,
                                   object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stopPolling() }
        }
        let wake = nc.addObserver(forName: NSWorkspace.didWakeNotification,
                                  object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.startPolling() }
        }
        sleepObservers = [sleep, wake]
    }
}
