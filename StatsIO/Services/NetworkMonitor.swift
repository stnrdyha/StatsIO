import Foundation
import Combine
import AppKit
import Darwin
import CoreWLAN
import SystemConfiguration

final class NetworkMonitor: ObservableObject {
    @Published private(set) var snapshot = NetworkSnapshot()

    private struct AppMeta {
        let name: String
        let isRegular: Bool
        let icon: NSImage?
    }

    private struct CounterPair {
        var rx: UInt64
        var tx: UInt64
    }

    private var timer: DispatchSourceTimer?
    private let statsQueue = DispatchQueue(label: "com.statsio.network.stats", qos: .utility)
    private let pingQueue = DispatchQueue(label: "com.statsio.network.ping", qos: .utility)
    private let nettopQueue = DispatchQueue(label: "com.statsio.network.nettop", qos: .utility)

    private var tickCount: Int = 0
    private var prevInterface: String? = nil
    private var prevCounters: CounterPair?
    private var prevTimestamp: TimeInterval = 0

    private var sessionRx: UInt64 = 0
    private var sessionTx: UInt64 = 0
    private var rxHistory: [Double] = Array(repeating: 0, count: 30)
    private var txHistory: [Double] = Array(repeating: 0, count: 30)

    private var isPinging = false
    private var isRunningNettop = false
    private var prevNettopCounters: [pid_t: CounterPair] = [:]
    private var prevNettopTimestamp: TimeInterval = 0

    private var cachedInternetLatency: Double?
    private var cachedGatewayLatency: Double?
    private var cachedTopApps: [NetworkAppUsage] = []
    private var cachedConnectionType = "Memeriksa..."
    private var cachedLocalIP = "-"
    private var cachedGatewayIP: String?
    private var cachedDNS: [String] = []
    private var cachedWiFi: WiFiDetails?

    func start(interval: TimeInterval = 2.0) {
        stop()
        triggerTick()

        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + interval, repeating: interval)
        source.setEventHandler { [weak self] in
            self?.triggerTick()
        }
        source.resume()
        timer = source
    }

    func stop() {
        timer?.cancel()
        timer = nil
        statsQueue.async { [weak self] in
            self?.prevInterface = nil
            self?.prevCounters = nil
            self?.prevTimestamp = 0
            self?.prevNettopCounters.removeAll()
            self?.prevNettopTimestamp = 0
        }
    }

    deinit {
        stop()
    }

    private func triggerTick() {
        let shouldRunHeavy = (tickCount % 2 == 0)
        tickCount += 1

        var metaMap: [pid_t: AppMeta] = [:]
        if shouldRunHeavy {
            for app in NSWorkspace.shared.runningApplications {
                let pid = app.processIdentifier
                guard pid > 0 else { continue }
                metaMap[pid] = AppMeta(
                    name: app.localizedName ?? "PID \(pid)",
                    isRegular: app.activationPolicy == .regular,
                    icon: app.icon
                )
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        statsQueue.async { [weak self] in
            guard let self else { return }

            let info = Self.readGlobalNetworkInfo()
            let activeIface = info.primaryInterface
            let counters = Self.readInterfaceBytes(targetInterface: activeIface)

            let elapsed = self.prevTimestamp > 0 ? max(now - self.prevTimestamp, 0.2) : 0
            self.prevTimestamp = now

            var rxRate: Double = 0
            var txRate: Double = 0

            if activeIface != self.prevInterface {
                self.prevInterface = activeIface
                self.prevCounters = counters
            } else if let prev = self.prevCounters, elapsed > 0, let cur = counters {
                let dRx = cur.rx >= prev.rx ? (cur.rx - prev.rx) : 0
                let dTx = cur.tx >= prev.tx ? (cur.tx - prev.tx) : 0
                self.sessionRx &+= dRx
                self.sessionTx &+= dTx
                rxRate = Double(dRx) / elapsed
                txRate = Double(dTx) / elapsed
                self.prevCounters = cur
            } else {
                self.prevCounters = counters
            }

            self.rxHistory.append(rxRate)
            self.txHistory.append(txRate)
            if self.rxHistory.count > 30 { self.rxHistory.removeFirst(self.rxHistory.count - 30) }
            if self.txHistory.count > 30 { self.txHistory.removeFirst(self.txHistory.count - 30) }

            if shouldRunHeavy || self.cachedConnectionType == "Memeriksa..." {
                self.cachedGatewayIP = info.gatewayIP
                self.cachedDNS = info.dnsServers
                if let iface = activeIface {
                    self.cachedLocalIP = Self.readIPv4Address(for: iface)
                } else {
                    self.cachedLocalIP = "-"
                }
                let wifiInfo = Self.readWiFiDetails(interfaceName: activeIface)
                self.cachedWiFi = wifiInfo
                self.cachedConnectionType = Self.classifyConnection(interfaceName: activeIface, wifi: wifiInfo)
            }

            let snap = NetworkSnapshot(
                downloadBytesPerSec: rxRate,
                uploadBytesPerSec: txRate,
                sessionDownloadBytes: self.sessionRx,
                sessionUploadBytes: self.sessionTx,
                bootDownloadBytes: counters?.rx ?? 0,
                bootUploadBytes: counters?.tx ?? 0,
                rxHistory: self.rxHistory,
                txHistory: self.txHistory,
                primaryInterface: activeIface ?? "-",
                connectionType: self.cachedConnectionType,
                localIP: self.cachedLocalIP,
                gatewayIP: self.cachedGatewayIP,
                dnsServers: self.cachedDNS,
                wifi: self.cachedWiFi,
                internetLatencyMs: self.cachedInternetLatency,
                gatewayLatencyMs: self.cachedGatewayLatency,
                topApps: self.cachedTopApps
            )

            DispatchQueue.main.async {
                self.snapshot = snap
            }

            if shouldRunHeavy {
                self.launchPing(gateway: info.gatewayIP)
                self.launchNettop(metaMap: metaMap, now: now)
            }
        }
    }

    // MARK: - Interface Byte Counters (64-bit NET_RT_IFLIST2)

    private static func readInterfaceBytes(targetInterface: String?) -> CounterPair? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &len, nil, 0) == 0 else {
            return nil
        }

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0
        var found = false

        let hdrSize = MemoryLayout<if_msghdr>.size
        let hdr2Size = MemoryLayout<if_msghdr2>.size

        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + hdrSize <= len {
                let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let msgLen = Int(hdr.ifm_msglen)
                if msgLen <= 0 || offset + msgLen > len { break }

                if hdr.ifm_type == UInt8(RTM_IFINFO2), offset + hdr2Size <= len {
                    let msg2 = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var nameBuf = [CChar](repeating: 0, count: 64)
                    if if_indextoname(UInt32(msg2.ifm_index), &nameBuf) != nil {
                        let name = String(cString: nameBuf)
                        if let target = targetInterface, !target.isEmpty {
                            if name == target {
                                totalRx = msg2.ifm_data.ifi_ibytes
                                totalTx = msg2.ifm_data.ifi_obytes
                                found = true
                                break
                            }
                        } else if Self.isPhysicalInterface(name) {
                            totalRx &+= msg2.ifm_data.ifi_ibytes
                            totalTx &+= msg2.ifm_data.ifi_obytes
                            found = true
                        }
                    }
                }
                offset += msgLen
            }
        }

        return found ? CounterPair(rx: totalRx, tx: totalTx) : nil
    }

    private static func isPhysicalInterface(_ name: String) -> Bool {
        if name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
            return true
        }
        return false
    }

    // MARK: - Global IP, Gateway, DNS (SystemConfiguration)

    private static func readGlobalNetworkInfo() -> (primaryInterface: String?, gatewayIP: String?, dnsServers: [String]) {
        let ipv4 = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let ipv6 = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv6" as CFString) as? [String: Any]
        let dns = SCDynamicStoreCopyValue(nil, "State:/Network/Global/DNS" as CFString) as? [String: Any]

        let primary = (ipv4?["PrimaryInterface"] as? String) ?? (ipv6?["PrimaryInterface"] as? String)
        let router = ipv4?["Router"] as? String
        let servers = (dns?["ServerAddresses"] as? [String]) ?? []
        return (primary, router, servers)
    }

    nonisolated private static func readIPv4Address(for interfaceName: String) -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return "-" }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let entry = current.pointee
            if let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: entry.ifa_name)
                if name == interfaceName {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let ok = getnameinfo(
                        addr,
                        socklen_t(addr.pointee.sa_len),
                        &host,
                        socklen_t(host.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    if ok == 0 {
                        return String(cString: host)
                    }
                }
            }
            ptr = entry.ifa_next
        }
        return "-"
    }

    // MARK: - Wi-Fi Details (CoreWLAN)

    private static func readWiFiDetails(interfaceName: String?) -> WiFiDetails? {
        let client = CWWiFiClient.shared()
        let iface: CWInterface?
        if let name = interfaceName, let named = client.interface(withName: name) {
            iface = named
        } else {
            iface = client.interface()
        }

        guard let wifi = iface, wifi.powerOn() else { return nil }
        let rssi = wifi.rssiValue()
        let noise = wifi.noiseMeasurement()
        let tx = wifi.transmitRate()
        let channel = wifi.wlanChannel()
        if rssi == 0 && tx <= 0 && channel == nil { return nil }

        let band: String
        switch channel?.channelBand {
        case .band2GHz: band = "2.4 GHz"
        case .band5GHz: band = "5 GHz"
        case .band6GHz: band = "6 GHz"
        default: band = "-"
        }

        let phy: String
        switch wifi.activePHYMode() {
        case .mode11ax: phy = "Wi-Fi 6 (ax)"
        case .mode11ac: phy = "Wi-Fi 5 (ac)"
        case .mode11n: phy = "Wi-Fi 4 (n)"
        case .mode11g: phy = "802.11g"
        case .mode11a: phy = "802.11a"
        case .mode11b: phy = "802.11b"
        case .modeNone: phy = "-"
        default: phy = "Wi-Fi"
        }

        return WiFiDetails(
            ssid: wifi.ssid(),
            rssi: rssi,
            noise: noise,
            txRateMbps: tx,
            channel: channel?.channelNumber,
            band: band,
            phyMode: phy
        )
    }

    private static func classifyConnection(interfaceName: String?, wifi: WiFiDetails?) -> String {
        guard let name = interfaceName, !name.isEmpty else { return "Terputus" }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") {
            return "VPN"
        }
        if name.hasPrefix("pdp_ip") {
            return "Seluler"
        }
        if wifi != nil && name == (CWWiFiClient.shared().interface()?.interfaceName ?? "en0") {
            return "Wi-Fi"
        }
        if name.hasPrefix("en") {
            return "Ethernet"
        }
        return name
    }

    // MARK: - Ping Latency (/sbin/ping)

    private func launchPing(gateway: String?) {
        guard !isPinging else { return }
        isPinging = true

        pingQueue.async { [weak self] in
            let netMs = Self.runPing(host: "1.1.1.1")
            let gwMs = gateway.flatMap { Self.runPing(host: $0) }

            guard let self else { return }
            self.statsQueue.async {
                self.cachedInternetLatency = netMs
                self.cachedGatewayLatency = gwMs
                self.isPinging = false
            }
        }
    }

    private static func runPing(host: String) -> Double? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/ping")
        // Di macOS, -W memakai milidetik dan -t batas total dalam detik
        process.arguments = ["-c", "1", "-W", "1200", "-t", "2", host]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        try? pipe.fileHandleForReading.close()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            return nil
        }

        for marker in ["time=", "time<"] {
            if let range = output.range(of: marker) {
                let tail = output[range.upperBound...]
                let numText = tail.prefix { $0.isNumber || $0 == "." }
                if let val = Double(numText) {
                    return val
                }
            }
        }
        return nil
    }

    // MARK: - Per-Process Network Usage (/usr/bin/nettop)

    private func launchNettop(metaMap: [pid_t: AppMeta], now: TimeInterval) {
        guard !isRunningNettop else { return }
        isRunningNettop = true

        nettopQueue.async { [weak self] in
            let parsed = Self.runNettop()
            guard let self else { return }

            self.statsQueue.async {
                defer { self.isRunningNettop = false }
                guard let currentMap = parsed else { return }

                let elapsed = self.prevNettopTimestamp > 0 ? max(now - self.prevNettopTimestamp, 0.5) : 0
                self.prevNettopTimestamp = now

                var rows: [NetworkAppUsage] = []
                rows.reserveCapacity(currentMap.count)

                for (pid, entry) in currentMap {
                    let prev = self.prevNettopCounters[pid]
                    var inRate: Double = 0
                    var outRate: Double = 0
                    if elapsed > 0, let prev {
                        let dIn = entry.counters.rx >= prev.rx ? (entry.counters.rx - prev.rx) : 0
                        let dOut = entry.counters.tx >= prev.tx ? (entry.counters.tx - prev.tx) : 0
                        inRate = Double(dIn) / elapsed
                        outRate = Double(dOut) / elapsed
                    }

                    let total = entry.counters.rx &+ entry.counters.tx
                    if total == 0 && inRate == 0 && outRate == 0 { continue }

                    let meta = metaMap[pid]
                    rows.append(NetworkAppUsage(
                        pid: pid,
                        name: meta?.name ?? entry.rawName,
                        bytesInPerSec: inRate,
                        bytesOutPerSec: outRate,
                        totalBytesIn: entry.counters.rx,
                        totalBytesOut: entry.counters.tx,
                        isRegularApp: meta?.isRegular ?? false,
                        icon: meta?.icon
                    ))
                }

                self.prevNettopCounters = currentMap.mapValues { $0.counters }
                self.cachedTopApps = rows
            }
        }
    }

    private static func runNettop() -> [pid_t: (rawName: String, counters: CounterPair)]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-P", "-L", "1", "-x", "-n", "-J", "bytes_in,bytes_out"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        try? pipe.fileHandleForReading.close()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            return nil
        }

        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        guard let headerLine = lines.first else { return nil }

        let headers = headerLine
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        guard let inIdx = headers.firstIndex(of: "bytes_in"),
              let outIdx = headers.firstIndex(of: "bytes_out") else {
            return nil
        }
        let procIdx = headers.firstIndex(of: "") ?? 0
        let maxNeeded = max(procIdx, max(inIdx, outIdx))

        var result: [pid_t: (rawName: String, counters: CounterPair)] = [:]
        for line in lines.dropFirst() {
            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            if cols.count <= maxNeeded { continue }

            let procField = cols[procIdx].trimmingCharacters(in: .whitespaces)
            guard let dotIdx = procField.lastIndex(of: "."),
                  let pid = pid_t(procField[procField.index(after: dotIdx)...]),
                  pid > 0 else {
                continue
            }

            let rawName = String(procField[..<dotIdx])
            let rx = UInt64(cols[inIdx].trimmingCharacters(in: .whitespaces)) ?? 0
            let tx = UInt64(cols[outIdx].trimmingCharacters(in: .whitespaces)) ?? 0

            if let existing = result[pid] {
                result[pid] = (
                    existing.rawName,
                    CounterPair(rx: existing.counters.rx &+ rx, tx: existing.counters.tx &+ tx)
                )
            } else {
                result[pid] = (rawName, CounterPair(rx: rx, tx: tx))
            }
        }

        return result
    }
}
