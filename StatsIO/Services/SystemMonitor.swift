import Foundation
import Combine
import IOKit
import AppKit
import Darwin

final class SystemMonitor: ObservableObject {
    @Published private(set) var snapshot = SystemSnapshot()

    private struct AppMeta {
        let name: String
        let isRegular: Bool
        let icon: NSImage?
    }

    private struct CPUTickState {
        var user: UInt32
        var system: UInt32
        var idle: UInt32
        var nice: UInt32
    }

    private var timer: DispatchSourceTimer?
    private let workerQueue = DispatchQueue(label: "com.statsio.system", qos: .utility)

    private var prevCPUTicks: [CPUTickState] = []
    private var prevProcTicks: [pid_t: UInt64] = [:]
    private var prevTimestamp: TimeInterval = 0

    private let eFreqsMHz: [Double]
    private let pFreqsMHz: [Double]

    private static let hostPort = mach_host_self()
    private static let timebaseRatio: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info.denom == 0 ? 1.0 : Double(info.numer) / Double(info.denom)
    }()

    init() {
        let tables = Self.readDVFSFrequencies()
        self.eFreqsMHz = tables.eFreqs
        self.pFreqsMHz = tables.pFreqs
    }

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
        workerQueue.async { [weak self] in
            self?.prevCPUTicks.removeAll()
            self?.prevProcTicks.removeAll()
            self?.prevTimestamp = 0
        }
    }

    deinit {
        stop()
    }

    /// Snapshot metadata NSRunningApplication dilakukan di main thread agar 100% aman untuk AppKit
    private func triggerTick() {
        var metaMap: [pid_t: AppMeta] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid > 0 else { continue }
            metaMap[pid] = AppMeta(
                name: app.localizedName ?? "PID \(pid)",
                isRegular: app.activationPolicy == .regular,
                icon: app.icon
            )
        }

        let now = ProcessInfo.processInfo.systemUptime
        workerQueue.async { [weak self] in
            guard let self else { return }
            let elapsed = self.prevTimestamp > 0 ? max(now - self.prevTimestamp, 0.2) : 0
            self.prevTimestamp = now

            var snap = SystemSnapshot()

            // 1. CPU utilization total & per-core
            let cpu = self.readCPUUsage()
            snap.cpuTotalPercent = cpu.total
            snap.perCorePercent = cpu.perCore

            // 2. GPU utilization & metadata (Apple Silicon AGXAccelerator)
            let gpu = Self.readGPUStats()
            snap.gpuModel = gpu.model
            snap.gpuCoreCount = gpu.coreCount
            snap.gpuUtilizationPercent = gpu.deviceUtil
            snap.gpuRendererPercent = gpu.rendererUtil
            snap.gpuTilerPercent = gpu.tilerUtil
            snap.gpuMemoryInUseBytes = gpu.memInUse

            // 3. Suhu CPU, GPU & Baterai via IOHIDEventSystemClient
            var rawTemp = StatsTemperatureReading()
            stats_read_hid_temperatures(&rawTemp)
            snap.temperatures = TemperatureSnapshot(
                cpuAvgC: rawTemp.cpuCount > 0 ? rawTemp.cpuAvg : nil,
                cpuMaxC: rawTemp.cpuCount > 0 ? rawTemp.cpuMax : nil,
                gpuAvgC: rawTemp.gpuCount > 0 ? rawTemp.gpuAvg : nil,
                gpuMaxC: rawTemp.gpuCount > 0 ? rawTemp.gpuMax : nil,
                batteryC: rawTemp.batteryCount > 0 ? rawTemp.batteryAvg : nil
            )

            // 4. Frekuensi E-Cluster & P-Cluster via IOReport + pmgr DVFS
            var freqSample = StatsCPUFreqSample()
            self.eFreqsMHz.withUnsafeBufferPointer { eBuf in
                self.pFreqsMHz.withUnsafeBufferPointer { pBuf in
                    stats_sample_cpu_freq(
                        eBuf.baseAddress, Int32(eBuf.count),
                        pBuf.baseAddress, Int32(pBuf.count),
                        &freqSample
                    )
                }
            }

            snap.eCluster = ClusterFrequency(
                name: "E-Cluster",
                coreCount: 4,
                currentMHz: freqSample.ready == 1 && freqSample.eFreqMHz > 0 ? freqSample.eFreqMHz : nil,
                minMHz: self.eFreqsMHz.first ?? 0,
                maxMHz: self.eFreqsMHz.last ?? 0,
                activePercent: freqSample.ready == 1 ? freqSample.eActivePct : 0
            )
            snap.pCluster = ClusterFrequency(
                name: "P-Cluster",
                coreCount: 4,
                currentMHz: freqSample.ready == 1 && freqSample.pFreqMHz > 0 ? freqSample.pFreqMHz : nil,
                minMHz: self.pFreqsMHz.first ?? 0,
                maxMHz: self.pFreqsMHz.last ?? 0,
                activePercent: freqSample.ready == 1 ? freqSample.pActivePct : 0
            )

            // 5. Aplikasi & proses berjalan beserta CPU% & RAM
            let procs = self.readProcesses(metaMap: metaMap, elapsed: elapsed)
            snap.allProcesses = Array(procs.sorted(by: { $0.cpuPercent > $1.cpuPercent }).prefix(12))
            snap.appProcesses = Array(
                procs.filter { $0.isRegularApp }
                    .sorted(by: { $0.cpuPercent > $1.cpuPercent })
                    .prefix(12)
            )
            DispatchQueue.main.async {
                self.snapshot = snap
            }
        }
    }

    // MARK: - CPU Usage (host_processor_info)

    private func readCPUUsage() -> (total: Double, perCore: [Double]) {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            Self.hostPort,
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else { return (0, []) }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let coreCount = Int(numCPUs)
        var currentTicks: [CPUTickState] = []
        currentTicks.reserveCapacity(coreCount)

        for core in 0..<coreCount {
            let base = core * Int(CPU_STATE_MAX)
            let user = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
            let system = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
            let idle = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
            let nice = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            currentTicks.append(CPUTickState(user: user, system: system, idle: idle, nice: nice))
        }

        defer { prevCPUTicks = currentTicks }
        guard prevCPUTicks.count == currentTicks.count else {
            return (0, Array(repeating: 0, count: coreCount))
        }

        var coreUsages: [Double] = []
        var totalUsed: UInt64 = 0
        var totalAll: UInt64 = 0

        for i in 0..<coreCount {
            let prev = prevCPUTicks[i]
            let cur = currentTicks[i]

            let dUser = UInt64(cur.user &- prev.user)
            let dSys = UInt64(cur.system &- prev.system)
            let dIdle = UInt64(cur.idle &- prev.idle)
            let dNice = UInt64(cur.nice &- prev.nice)

            let used = dUser + dSys + dNice
            let all = used + dIdle

            totalUsed += used
            totalAll += all
            coreUsages.append(all > 0 ? (Double(used) / Double(all)) * 100.0 : 0)
        }

        let totalPct = totalAll > 0 ? (Double(totalUsed) / Double(totalAll)) * 100.0 : 0
        return (totalPct, coreUsages)
    }

    // MARK: - GPU Usage (AGXAccelerator)

    private static func readGPUStats() -> (
        model: String,
        coreCount: Int,
        deviceUtil: Double,
        rendererUtil: Double,
        tilerUtil: Double,
        memInUse: UInt64
    ) {
        var service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        if service == IO_OBJECT_NULL {
            service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        }
        guard service != IO_OBJECT_NULL else {
            return ("GPU", 0, 0, 0, 0, 0)
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return ("GPU", 0, 0, 0, 0, 0)
        }

        let model = (props["model"] as? String) ?? "Apple Silicon"
        let cores = (props["gpu-core-count"] as? NSNumber)?.intValue ?? 0

        if let perf = props["PerformanceStatistics"] as? [String: Any] {
            let dev = (perf["Device Utilization %"] as? NSNumber)?.doubleValue ?? 0
            let ren = (perf["Renderer Utilization %"] as? NSNumber)?.doubleValue ?? 0
            let til = (perf["Tiler Utilization %"] as? NSNumber)?.doubleValue ?? 0
            let mem = (perf["In use system memory"] as? NSNumber)?.uint64Value ?? 0
            return (model, cores, dev, ren, til, mem)
        }

        return (model, cores, 0, 0, 0, 0)
    }

    // MARK: - Running Processes (libproc)

    private func readProcesses(metaMap: [pid_t: AppMeta], elapsed: TimeInterval) -> [ProcessUsage] {
        let estimatedBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard estimatedBytes > 0 else { return [] }

        let capacity = Int(estimatedBytes) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesWritten = proc_listpids(
            UInt32(PROC_ALL_PIDS),
            0,
            &pids,
            Int32(pids.count * MemoryLayout<pid_t>.stride)
        )
        guard bytesWritten > 0 else { return [] }

        let count = Int(bytesWritten) / MemoryLayout<pid_t>.stride
        var newTicks: [pid_t: UInt64] = [:]
        newTicks.reserveCapacity(count)

        var list: [ProcessUsage] = []
        list.reserveCapacity(128)

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 0 { continue }

            var taskInfo = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            let ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, size)
            guard ret == size else { continue }

            let totalTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            newTicks[pid] = totalTicks

            var cpuPct: Double = 0
            if elapsed > 0, let prev = prevProcTicks[pid], totalTicks >= prev {
                let deltaNs = Double(totalTicks - prev) * Self.timebaseRatio
                cpuPct = (deltaNs / (elapsed * 1_000_000_000.0)) * 100.0
            }

            let meta = metaMap[pid]
            let isGUI = meta?.isRegular ?? false
            // Abaikan proses latar belakang yang idle 0% agar daftar tetap ringan
            if !isGUI && cpuPct < 0.2 { continue }

            let name: String
            if let appName = meta?.name {
                name = appName
            } else {
                var buf = [CChar](repeating: 0, count: 256)
                let len = proc_name(pid, &buf, UInt32(buf.count))
                name = len > 0 ? String(cString: buf) : "PID \(pid)"
            }

            list.append(ProcessUsage(
                pid: pid,
                name: name,
                cpuPercent: cpuPct,
                memoryBytes: taskInfo.pti_resident_size,
                isRegularApp: isGUI,
                icon: meta?.icon
            ))
        }

        prevProcTicks = newTicks
        return list
    }

    // MARK: - DVFS Frequency Tables (pmgr)

    private static func readDVFSFrequencies() -> (eFreqs: [Double], pFreqs: [Double]) {
         var iterator: io_iterator_t = 0
         guard IOServiceGetMatchingServices(
             kIOMainPortDefault,
             IOServiceMatching("AppleARMIODevice"),
             &iterator
         ) == KERN_SUCCESS else {
             return ([], [])
         }
         defer { IOObjectRelease(iterator) }

         var eFreqs: [Double] = []
         var pFreqs: [Double] = []

         var service = IOIteratorNext(iterator)
         while service != IO_OBJECT_NULL {
             if eFreqs.isEmpty {
                 let c1 = parseVoltageStates(service: service, key: "voltage-states1-sram")
                 let c2 = c1.isEmpty ? parseVoltageStates(service: service, key: "voltage-states1") : c1
                 if !c2.isEmpty { eFreqs = c2 }
             }
             if pFreqs.isEmpty {
                 let c1 = parseVoltageStates(service: service, key: "voltage-states5-sram")
                 let c2 = c1.isEmpty ? parseVoltageStates(service: service, key: "voltage-states5") : c1
                 if !c2.isEmpty { pFreqs = c2 }
             }

             IOObjectRelease(service)
             if !eFreqs.isEmpty && !pFreqs.isEmpty {
                 break
             }
             service = IOIteratorNext(iterator)
         }
         return (eFreqs, pFreqs)
     }

    private static func parseVoltageStates(service: io_registry_entry_t, key: String) -> [Double] {
        guard let rawData = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? Data else {
            return []
        }

        let bytes = Array(rawData)
        var freqs: [Double] = []
        var offset = 0

        // Tiap entri berukuran 8 byte: [4 byte frekuensi LE, 4 byte voltase LE]
        while offset + 8 <= bytes.count {
            let b0 = UInt32(bytes[offset])
            let b1 = UInt32(bytes[offset + 1]) << 8
            let b2 = UInt32(bytes[offset + 2]) << 16
            let b3 = UInt32(bytes[offset + 3]) << 24
            let rawFreq = b0 | b1 | b2 | b3
            if rawFreq > 0 {
                let mhz = rawFreq > 1_000_000 ? Double(rawFreq) / 1_000_000.0 : Double(rawFreq)
                freqs.append(mhz)
            }
            offset += 8
        }
        return freqs.sorted()
    }
}
