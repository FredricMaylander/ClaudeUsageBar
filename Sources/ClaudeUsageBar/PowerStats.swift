import Foundation
import Darwin
import IOKit
import IOKit.ps

/// Lightweight self-measurement: reports roughly what fraction of the battery
/// this app eats per hour, plus whether the Mac is currently on battery or AC.
///
/// The conversion from CPU time to battery percent is necessarily an estimate
/// (no public API exposes per-process energy), so the displayed value is
/// labeled "(est.)". All readings are O(1) syscalls and read-only.
enum PowerStats {
    /// Captured at first access, which happens during app launch.
    static let launchDate: Date = Date()

    // MARK: - Tunables for the energy estimate
    //
    // Apple Silicon efficiency cores consume roughly ~0.1–0.2 W while doing
    // bursty low-utilization work. We use 0.15 J per CPU-second as a
    // middle-of-the-road estimate. This is approximate by design.
    private static let joulesPerCPUSecond: Double = 0.15

    /// Each 120 s tick also does one HTTPS GET, one SQLite copy + read, and
    /// one AES decrypt. These have energy costs that don't show up in
    /// `rusage` (radio wake, flash, SoC wake). We add a fixed per-tick
    /// overhead to account for them.
    private static let joulesPerTick: Double = 1.0
    private static let ticksPerHour: Double = 30.0  // 3600 / 120

    // MARK: - CPU time

    /// Total user+system CPU seconds consumed by this process since it started.
    static func currentCPUSeconds() -> Double {
        var ru = rusage()
        guard getrusage(RUSAGE_SELF, &ru) == 0 else { return 0 }
        let user = Double(ru.ru_utime.tv_sec) + Double(ru.ru_utime.tv_usec) / 1_000_000
        let sys  = Double(ru.ru_stime.tv_sec) + Double(ru.ru_stime.tv_usec) / 1_000_000
        return user + sys
    }

    // MARK: - Power source

    /// "battery", "AC power", or "?".
    static func powerSourceLabel() -> String {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return "?"
        }
        let type = IOPSGetProvidingPowerSourceType(blob).takeUnretainedValue() as String
        if type == (kIOPMBatteryPowerKey as String) { return "battery" }
        if type == (kIOPMACPowerKey      as String) { return "AC power" }
        return type
    }

    // MARK: - Battery capacity (Wh)

    /// Returns the Mac's battery capacity in watt-hours, or nil on desktops
    /// (Mac mini, Studio, Pro) that have no battery. Computed from the IOKit
    /// `AppleSmartBattery` service as `DesignCapacity (mAh) * Voltage (mV) / 1e6`.
    static func batteryCapacityWh() -> Double? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = unmanaged?.takeRetainedValue() as? [String: Any] else {
            return nil
        }

        func num(_ key: String) -> Double? {
            if let n = dict[key] as? NSNumber { return n.doubleValue }
            return nil
        }

        // DesignCapacity is the most stable key across macOS versions.
        let mAh = num("DesignCapacity")
              ?? num("AppleRawMaxCapacity")
              ?? num("MaxCapacity")
        let mV  = num("Voltage") ?? num("DesignVoltage")

        guard let mAh, let mV, mAh > 0, mV > 0 else { return nil }
        return (mAh * mV) / 1_000_000  // Wh
    }

    // MARK: - Summary line

    /// One-line human summary, e.g.
    ///   "On battery · ~0.003 %/hr (est.)"
    ///   "On AC power · ~0.003 %/hr (est.)"
    ///   "On battery · measuring…"
    static func summaryLine() -> String {
        let source = powerSourceLabel()
        let prefix: String
        switch source {
        case "battery":  prefix = "On battery"
        case "AC power": prefix = "On AC power"
        default:         prefix = "Power: \(source)"
        }

        let uptime = Date().timeIntervalSince(launchDate)
        // Don't report a rate until startup transients have settled.
        guard uptime >= 30 else {
            return "\(prefix) · measuring…"
        }

        let cpuSecPerHour = (currentCPUSeconds() / uptime) * 3600.0

        // Total energy per hour = CPU work + per-tick I/O overhead.
        let joulesPerHour = cpuSecPerHour * joulesPerCPUSecond + joulesPerTick * ticksPerHour
        let whPerHour = joulesPerHour / 3600.0  // 3600 J = 1 Wh

        // Fall back to a typical MacBook battery (≈70 Wh) on machines without one.
        let batteryWh = batteryCapacityWh() ?? 70.0
        let percentPerHour = (whPerHour / batteryWh) * 100.0

        return "\(prefix) · \(formatBatteryDrain(percentPerHour))"
    }

    private static func formatBatteryDrain(_ pct: Double) -> String {
        if pct < 0.0005 {
            return "<0.001 %/hr (est.)"
        }
        if pct < 0.01 {
            return String(format: "~%.3f %%/hr (est.)", pct)
        }
        if pct < 0.1 {
            return String(format: "~%.2f %%/hr (est.)", pct)
        }
        return String(format: "~%.1f %%/hr (est.)", pct)
    }
}
