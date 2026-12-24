import Foundation
import Combine
import IOKit

struct PowerSnapshot {
    var isExternalConnected: Bool = false
    var isCharging: Bool = false
    var batteryPercent: Int = 0

    // Sisi sel baterai (V * A = daya bersih masuk/keluar sel)
    var batteryVoltageV: Double = 0
    var batteryAmperageA: Double = 0
    var batteryWatts: Double = 0

    // Sisi input sistem USB-C dari PowerTelemetryData
    var systemPowerInW: Double = 0
    var systemVoltageInV: Double = 0
    var systemCurrentInA: Double = 0
    var systemLoadW: Double = 0

    // ETA & kapasitas raw
    var avgTimeToFullMin: Int? = nil
    var etaSource: String = "-"
    var rawCurrentCapacity: Int = 0
    var rawMaxCapacity: Int = 0

    // Info charger (AdapterDetails)
    var adapterManufacturer: String? = nil
    var adapterName: String? = nil
    var adapterWatts: Int? = nil
    var adapterVoltageV: Double? = nil
    var adapterCurrentA: Double? = nil
    var adapterModel: String? = nil
    var adapterSerial: String? = nil

    /// Daya utama untuk menu bar: prioritaskan daya masuk USB-C, fallback ke daya sel
    var displayWatts: Double {
        if systemPowerInW > 0 { return systemPowerInW }
        return abs(batteryWatts)
    }

    var isAppleAdapter: Bool {
        adapterManufacturer?.lowercased().contains("apple") ?? false
    }

    var etaFormatted: String {
        if !isExternalConnected {
            return "Tidak dicas"
        }
        if !isCharging {
            return batteryPercent >= 80 ? "Ditahan / Penuh" : "Tidak mengisi"
        }
        guard let mins = avgTimeToFullMin, mins > 0 else {
            return "Menghitung..."
        }
        let hours = mins / 60
        let rem = mins % 60
        return hours > 0 ? "\(hours)j \(rem)m" : "\(rem) mnt"
    }
}

final class PowerMonitor: ObservableObject {
    @Published private(set) var snapshot = PowerSnapshot()

    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.statsio.power", qos: .utility)

    func start(interval: TimeInterval = 2.0) {
        stop()
        refresh()

        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + interval, repeating: interval)
        source.setEventHandler { [weak self] in
            self?.refresh()
        }
        source.resume()
        timer = source
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func refresh() {
        queue.async { [weak self] in
            let latest = Self.readSnapshot()
            DispatchQueue.main.async {
                self?.snapshot = latest
            }
        }
    }

    deinit {
        stop()
    }

    // MARK: - IOKit Reader

    private static func readSnapshot() -> PowerSnapshot {
        var snap = PowerSnapshot()

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != IO_OBJECT_NULL else { return snap }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return snap
        }

        // Status koneksi & charging
        snap.isExternalConnected = (props["ExternalConnected"] as? Bool) ?? false
        snap.isCharging = (props["IsCharging"] as? Bool) ?? false

        // Sisi sel baterai (signed 64-bit agar nilai discharge negatif terbaca benar)
        let voltageMv = (props["Voltage"] as? NSNumber)?.doubleValue ?? 0
        let ampMa = signedInt64(props["InstantAmperage"]) ?? 0
        snap.batteryVoltageV = voltageMv / 1000.0
        snap.batteryAmperageA = Double(ampMa) / 1000.0
        snap.batteryWatts = snap.batteryVoltageV * snap.batteryAmperageA

        // Data baterai bersarang (BatteryData)
        if let batteryData = props["BatteryData"] as? [String: Any] {
            let currentPct = (batteryData["CurrentCapacity"] as? NSNumber)?.intValue
            let rawCurrent = (batteryData["AppleRawCurrentCapacity"] as? NSNumber)?.intValue ?? 0
            let rawMax = (batteryData["AppleRawMaxCapacity"] as? NSNumber)?.intValue ?? 0

            snap.rawCurrentCapacity = rawCurrent
            snap.rawMaxCapacity = rawMax

            if let pct = currentPct {
                snap.batteryPercent = pct
            } else if rawMax > 0 {
                snap.batteryPercent = Int((Double(rawCurrent) / Double(rawMax)) * 100.0)
            }
        }

        // Telemetri input USB-C (PowerTelemetryData)
        if let telemetry = props["PowerTelemetryData"] as? [String: Any] {
            snap.systemPowerInW = ((telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
            snap.systemVoltageInV = ((telemetry["SystemVoltageIn"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
            snap.systemCurrentInA = ((telemetry["SystemCurrentIn"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
            snap.systemLoadW = ((telemetry["SystemLoad"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
        }

        // ETA penuh
        let avgFull = (props["AvgTimeToFull"] as? NSNumber)?.intValue ?? 65535
        if snap.isCharging && avgFull > 0 && avgFull < 65535 {
            snap.avgTimeToFullMin = avgFull
            snap.etaSource = "macOS"
        } else if snap.isCharging && snap.rawMaxCapacity > snap.rawCurrentCapacity && ampMa > 50 {
            let remainingMah = Double(snap.rawMaxCapacity - snap.rawCurrentCapacity)
            snap.avgTimeToFullMin = Int((remainingMah / Double(ampMa)) * 60.0)
            snap.etaSource = "Estimasi*"
        }

        // Info charger (AdapterDetails) — terisi saat ExternalConnected == true
        if let adapter = props["AdapterDetails"] as? [String: Any] {
            snap.adapterManufacturer = nonEmptyString(adapter["Manufacturer"])
            snap.adapterName = nonEmptyString(adapter["Name"]) ?? nonEmptyString(adapter["Description"])
            snap.adapterSerial = nonEmptyString(adapter["SerialString"])

            if let w = (adapter["Watts"] as? NSNumber)?.intValue, w > 0 {
                snap.adapterWatts = w
            }
            if let vMv = (adapter["AdapterVoltage"] as? NSNumber)?.doubleValue, vMv > 0 {
                snap.adapterVoltageV = vMv / 1000.0
            }
            if let cMa = (adapter["Current"] as? NSNumber)?.doubleValue, cMa > 0 {
                snap.adapterCurrentA = cMa / 1000.0
            }
            if let model = adapter["Model"] {
                let text = String(describing: model).trimmingCharacters(in: .whitespacesAndNewlines)
                snap.adapterModel = (text.isEmpty || text == "0") ? nil : text
            }
        }

        return snap
    }

    private static func signedInt64(_ value: Any?) -> Int64? {
        if let n = value as? NSNumber {
            return Int64(bitPattern: n.uint64Value)
        }
        if let u = value as? UInt64 {
            return Int64(bitPattern: u)
        }
        if let i = value as? Int64 {
            return i
        }
        return nil
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
