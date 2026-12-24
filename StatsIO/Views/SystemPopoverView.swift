import SwiftUI
import AppKit

struct SystemPopoverView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject private var settings = AppSettings.shared
    @State private var showAllProcesses = false

    private var snap: SystemSnapshot { monitor.snapshot }

    private var displayedProcesses: [ProcessUsage] {
        showAllProcesses ? snap.allProcesses : snap.appProcesses
    }

    private var coreValues: [Double] {
        if !snap.perCorePercent.isEmpty {
            return snap.perCorePercent
        }
        let total = max(snap.eCluster.coreCount + snap.pCluster.coreCount, 8)
        return Array(repeating: 0, count: total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header CPU & GPU
            HStack(spacing: 10) {
                MetricCard(
                    title: "CPU Total",
                    value: String(format: "%.1f%%", snap.cpuTotalPercent),
                    subtitle: "\(coreValues.count) \(settings.t("core", "cores"))",
                    progress: min(max(snap.cpuTotalPercent / 100.0, 0), 1),
                    tint: .blue
                )
                MetricCard(
                    title: "GPU Total",
                    value: String(format: "%.1f%%", snap.gpuUtilizationPercent),
                    subtitle: snap.gpuCoreCount > 0
                        ? "\(snap.gpuCoreCount) \(settings.t("core", "cores")) · \(snap.formattedGPUMemory)"
                        : snap.formattedGPUMemory,
                    progress: min(max(snap.gpuUtilizationPercent / 100.0, 0), 1),
                    tint: .purple
                )
            }

            // Suhu Real-Time
            VStack(alignment: .leading, spacing: 6) {
                Text(settings.t("Suhu Real-Time", "Real-Time Temp"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TempCard(
                        title: "CPU",
                        tempC: snap.temperatures.cpuAvgC,
                        detail: snap.temperatures.cpuMaxC.map { String(format: "Max %.0f°", $0) } ?? "Real-time",
                        warmThreshold: 65,
                        hotThreshold: 85
                    )
                    TempCard(
                        title: "GPU",
                        tempC: snap.temperatures.gpuAvgC,
                        detail: snap.temperatures.gpuMaxC.map { String(format: "Max %.0f°", $0) } ?? "Real-time",
                        warmThreshold: 65,
                        hotThreshold: 85
                    )
                    TempCard(
                        title: settings.t("Baterai", "Battery"),
                        tempC: snap.temperatures.batteryC,
                        detail: "Real-time",
                        warmThreshold: 38,
                        hotThreshold: 45
                    )
                }
            }

            Divider()

            // Frekuensi & Beban Core (Apple M1)
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t("Frekuensi & Beban Core (Apple M1)", "Frequency & Core Load (Apple M1)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ClusterBarRow(cluster: snap.eCluster, tint: .cyan)
                ClusterBarRow(cluster: snap.pCluster, tint: .orange)

                HStack(spacing: 5) {
                    ForEach(Array(coreValues.enumerated()), id: \.offset) { idx, usage in
                        let isECore = idx < snap.eCluster.coreCount
                        let label = isECore ? "E\(idx)" : "P\(idx - snap.eCluster.coreCount)"
                        CoreBarView(
                            label: label,
                            usagePercent: usage,
                            tint: isECore ? .cyan : .orange
                        )
                    }
                }
                .padding(.top, 2)
            }

            Divider()

            // Aplikasi & Proses Berjalan
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(settings.t("Aplikasi Berjalan", "Running Apps"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $showAllProcesses) {
                        Text(settings.t("Aplikasi", "Apps")).tag(false)
                        Text(settings.t("Semua", "All")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.mini)
                    .frame(width: 120)
                }

                ScrollView {
                    VStack(spacing: 6) {
                        if displayedProcesses.isEmpty {
                            Text(settings.t("Mengumpulkan data proses...", "Collecting process data..."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(displayedProcesses) { proc in
                                HStack(spacing: 7) {
                                    if let icon = proc.icon {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 16, height: 16)
                                    } else {
                                        Image(systemName: "app.dashed")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 16, height: 16)
                                    }

                                    Text(proc.name)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Spacer()

                                    Text(proc.formattedMemory)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 54, alignment: .trailing)

                                    Text(String(format: "%.1f%%", proc.cpuPercent))
                                        .font(.system(size: 10, design: .monospaced).weight(.medium))
                                        .frame(width: 48, alignment: .trailing)
                                }
                                .padding(.vertical, 1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 185)

                Text(
                    settings.t(
                        "Catatan: 100% = 1 core penuh (sesuai Activity Monitor).",
                        "Note: 100% = 1 full core (matches Activity Monitor)."
                    )
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Divider()

            // Footer
            HStack(spacing: 8) {
                Text(String(format: "Renderer %.0f%% · Tiler %.0f%%", snap.gpuRendererPercent, snap.gpuTilerPercent))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NotificationCenter.default.post(name: .openStatsIOSettings, object: nil)
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(settings.t("Pengaturan", "Settings"))

                Button(settings.t("Keluar", "Quit")) {
                    NSApplication.shared.terminate(nil)
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 330)
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String
    let progress: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.2))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(geo.size.width * progress, progress > 0 ? 4 : 0))
                }
            }
            .frame(height: 5)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct TempCard: View {
    let title: String
    let tempC: Double?
    let detail: String
    let warmThreshold: Double
    let hotThreshold: Double

    private var tempColor: Color {
        guard let tempC else { return .secondary }
        if tempC >= hotThreshold { return .red }
        if tempC >= warmThreshold { return .orange }
        return .green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(tempC.map { String(format: "%.1f°C", $0) } ?? "--.-°C")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(tempColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(detail)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct ClusterBarRow: View {
    let cluster: ClusterFrequency
    let tint: Color

    private var ratio: Double {
        guard let mhz = cluster.currentMHz, mhz > 0, cluster.maxMHz > 0 else { return 0 }
        let span = cluster.maxMHz - cluster.minMHz
        let raw = span > 0 ? (mhz - cluster.minMHz) / span : (mhz / cluster.maxMHz)
        return min(max(raw, 0), 1)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("\(cluster.name) (\(cluster.coreCount))")
                .font(.caption2)
                .frame(width: 86, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.2))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(geo.size.width * ratio, ratio > 0 ? 4 : 0))
                }
            }
            .frame(height: 6)

            Text(cluster.formattedCurrent)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 64, alignment: .trailing)
        }
    }
}

private struct CoreBarView: View {
    let label: String
    let usagePercent: Double
    let tint: Color

    private var ratio: Double {
        min(max(usagePercent / 100.0, 0), 1)
    }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.secondary.opacity(0.18))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(tint)
                        .frame(height: max(geo.size.height * ratio, ratio > 0 ? 2 : 0))
                }
            }
            .frame(height: 28)

            Text(label)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
