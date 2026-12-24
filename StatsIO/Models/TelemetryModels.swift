import Foundation
import AppKit

struct TemperatureSnapshot {
    var cpuAvgC: Double? = nil
    var cpuMaxC: Double? = nil
    var gpuAvgC: Double? = nil
    var gpuMaxC: Double? = nil
    var batteryC: Double? = nil
}

struct ClusterFrequency {
    var name: String
    var coreCount: Int
    var currentMHz: Double? = nil
    var minMHz: Double = 0
    var maxMHz: Double = 0
    var activePercent: Double = 0

    var formattedCurrent: String {
        guard let mhz = currentMHz, mhz > 0 else { return "-- MHz" }
        if mhz >= 1000 {
            return String(format: "%.2f GHz", mhz / 1000.0)
        }
        return String(format: "%.0f MHz", mhz)
    }
}

struct ProcessUsage: Identifiable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let cpuPercent: Double
    let memoryBytes: UInt64
    let isRegularApp: Bool
    let icon: NSImage?

    var formattedMemory: String {
        let mb = Double(memoryBytes) / (1024.0 * 1024.0)
        if mb >= 1024.0 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", mb)
    }
}

struct SystemSnapshot {
    var cpuTotalPercent: Double = 0
    var perCorePercent: [Double] = []

    var gpuModel: String = "Apple M1"
    var gpuCoreCount: Int = 7
    var gpuUtilizationPercent: Double = 0
    var gpuRendererPercent: Double = 0
    var gpuTilerPercent: Double = 0
    var gpuMemoryInUseBytes: UInt64 = 0

    var temperatures = TemperatureSnapshot()

    var eCluster = ClusterFrequency(name: "E-Cluster", coreCount: 4)
    var pCluster = ClusterFrequency(name: "P-Cluster", coreCount: 4)

    var allProcesses: [ProcessUsage] = []
    var appProcesses: [ProcessUsage] = []

    var formattedGPUMemory: String {
        let mb = Double(gpuMemoryInUseBytes) / (1024.0 * 1024.0)
        if mb >= 1024.0 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", mb)
    }

    var menuBarTitle: String {
        let cpuT = temperatures.cpuAvgC.map { String(format: "%.0f°", $0) } ?? "--°"
        let gpuT = temperatures.gpuAvgC.map { String(format: "%.0f°", $0) } ?? "--°"
        return String(format: "CPU %.0f%% %@ | GPU %.0f%% %@", cpuTotalPercent, cpuT, gpuUtilizationPercent, gpuT)
    }
}

struct WiFiDetails {
    var ssid: String?
    var rssi: Int
    var noise: Int
    var txRateMbps: Double
    var channel: Int?
    var band: String
    var phyMode: String

    var snr: Int { rssi - noise }
}

struct NetworkAppUsage: Identifiable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let bytesInPerSec: Double
    let bytesOutPerSec: Double
    let totalBytesIn: UInt64
    let totalBytesOut: UInt64
    let isRegularApp: Bool
    let icon: NSImage?

    var totalRatePerSec: Double { bytesInPerSec + bytesOutPerSec }
    var totalBytes: UInt64 { totalBytesIn &+ totalBytesOut }
}

struct NetworkSnapshot {
    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0
    var sessionDownloadBytes: UInt64 = 0
    var sessionUploadBytes: UInt64 = 0
    var bootDownloadBytes: UInt64 = 0
    var bootUploadBytes: UInt64 = 0

    var rxHistory: [Double] = []
    var txHistory: [Double] = []

    var primaryInterface: String = "-"
    var connectionType: String = "Memeriksa..."
    var localIP: String = "-"
    var gatewayIP: String? = nil
    var dnsServers: [String] = []
    var wifi: WiFiDetails? = nil

    var internetLatencyMs: Double? = nil
    var gatewayLatencyMs: Double? = nil

    var topApps: [NetworkAppUsage] = []

    var menuBarTitle: String {
        let down = NetworkFormat.compactRate(downloadBytesPerSec)
        let up = NetworkFormat.compactRate(uploadBytesPerSec)
        return "↓ \(down) ↑ \(up)"
    }
}

enum NetworkFormat {
    static func compactRate(_ bps: Double) -> String {
        if bps < 1024 {
            return String(format: "%.0fB", max(0, bps))
        }
        let kb = bps / 1024.0
        if kb < 1024 {
            return kb < 100 ? String(format: "%.1fK", kb) : String(format: "%.0fK", kb)
        }
        let mb = kb / 1024.0
        if mb < 1024 {
            return mb < 10 ? String(format: "%.1fM", mb) : String(format: "%.0fM", mb)
        }
        return String(format: "%.1fG", mb / 1024.0)
    }

    static func rate(_ bps: Double) -> String {
        if bps < 1024 {
            return String(format: "%.0f B/s", max(0, bps))
        }
        let kb = bps / 1024.0
        if kb < 1024 {
            return kb < 100 ? String(format: "%.1f KB/s", kb) : String(format: "%.0f KB/s", kb)
        }
        let mb = kb / 1024.0
        if mb < 1024 {
            return String(format: "%.2f MB/s", mb)
        }
        return String(format: "%.2f GB/s", mb / 1024.0)
    }

    static func bytes(_ value: UInt64) -> String {
        let b = Double(value)
        if b < 1024 { return "\(value) B" }
        let kb = b / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        let gb = mb / 1024.0
        if gb < 1024 { return String(format: "%.2f GB", gb) }
        return String(format: "%.2f TB", gb / 1024.0)
    }
}
