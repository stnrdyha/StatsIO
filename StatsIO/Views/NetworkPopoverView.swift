import SwiftUI
import AppKit

struct NetworkPopoverView: View {
    @ObservedObject var monitor: NetworkMonitor
    @ObservedObject private var settings = AppSettings.shared
    @State private var sortByTotal = false

    private var snap: NetworkSnapshot { monitor.snapshot }

    private var sortedApps: [NetworkAppUsage] {
        let sorted: [NetworkAppUsage]
        if sortByTotal {
            sorted = snap.topApps.sorted { $0.totalBytes > $1.totalBytes }
        } else {
            sorted = snap.topApps.sorted {
                if abs($0.totalRatePerSec - $1.totalRatePerSec) > 1 {
                    return $0.totalRatePerSec > $1.totalRatePerSec
                }
                return $0.totalBytes > $1.totalBytes
            }
        }
        return Array(sorted.prefix(12))
    }

    private var maxChartRate: Double {
        max(snap.rxHistory.max() ?? 0, snap.txHistory.max() ?? 0, 1024)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SpeedCard(
                    title: "Download",
                    symbol: "arrow.down.circle.fill",
                    rate: NetworkFormat.rate(snap.downloadBytesPerSec),
                    sessionText: "\(settings.t("Sesi", "Session")) \(NetworkFormat.bytes(snap.sessionDownloadBytes))",
                    bootText: "Boot \(NetworkFormat.bytes(snap.bootDownloadBytes))",
                    tint: .blue
                )
                SpeedCard(
                    title: "Upload",
                    symbol: "arrow.up.circle.fill",
                    rate: NetworkFormat.rate(snap.uploadBytesPerSec),
                    sessionText: "\(settings.t("Sesi", "Session")) \(NetworkFormat.bytes(snap.sessionUploadBytes))",
                    bootText: "Boot \(NetworkFormat.bytes(snap.bootUploadBytes))",
                    tint: .orange
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(settings.t("Grafik Kecepatan", "Speed Graph"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(settings.t("Puncak", "Peak")) \(NetworkFormat.compactRate(maxChartRate))/s")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                TrafficSparkline(
                    rxValues: snap.rxHistory,
                    txValues: snap.txHistory,
                    maxValue: maxChartRate
                )
                .frame(height: 52)
                .padding(6)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                LatencyBadge(label: "1.1.1.1", ms: snap.internetLatencyMs)
                LatencyBadge(label: "Router", ms: snap.gatewayLatencyMs)
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.t("Koneksi", "Connection"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(settings.localizedConnectionType(snap.connectionType))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .lineLimit(1)
                    Text(snap.primaryInterface)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 4) {
                if let wifi = snap.wifi, snap.connectionType == "Wi-Fi" {
                    InfoRow(
                        label: "Wi-Fi",
                        value: wifi.ssid ?? settings.t("Tersambung (izin Lokasi)", "Connected (Location needed)")
                    )
                    InfoRow(
                        label: settings.t("Sinyal", "Signal"),
                        value: "\(wifi.rssi) dBm · SNR \(wifi.snr) dB"
                    )
                    InfoRow(
                        label: "Link",
                        value: String(format: "%.0f Mbps · Ch %@ (%@)", wifi.txRateMbps, wifi.channel.map(String.init) ?? "-", wifi.band)
                    )
                }
                InfoRow(label: settings.t("IP Lokal", "Local IP"), value: snap.localIP)
                if let gw = snap.gatewayIP {
                    InfoRow(label: "Gateway", value: gw)
                }
                if !snap.dnsServers.isEmpty {
                    InfoRow(label: "DNS", value: snap.dnsServers.prefix(2).joined(separator: ", "))
                }
            }
            .padding(9)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(settings.t("Aplikasi Jaringan", "Network Apps"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $sortByTotal) {
                        Text(settings.t("Cepat", "Rate")).tag(false)
                        Text("Total").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.mini)
                    .frame(width: 112)
                }

                ScrollView {
                    VStack(spacing: 5) {
                        if sortedApps.isEmpty {
                            Text(settings.t("Mengumpulkan data nettop...", "Collecting nettop data..."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(sortedApps) { app in
                                HStack(spacing: 7) {
                                    if let icon = app.icon {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 16, height: 16)
                                    } else {
                                        Image(systemName: "network")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 16, height: 16)
                                    }

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.name)
                                            .font(.caption)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Text("Total \(NetworkFormat.bytes(app.totalBytes))")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 1) {
                                        Text("↓ \(NetworkFormat.compactRate(app.bytesInPerSec))")
                                            .font(.system(size: 10, design: .monospaced).weight(.medium))
                                            .foregroundStyle(.blue)
                                        Text("↑ \(NetworkFormat.compactRate(app.bytesOutPerSec))")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(.orange)
                                    }
                                    .frame(width: 62, alignment: .trailing)
                                }
                                .padding(.vertical, 1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 165)
            }

            Divider()

            HStack(spacing: 8) {
                Text(snap.wifi?.phyMode ?? "\(settings.t("Antarmuka", "Interface")) \(snap.primaryInterface)")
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

private struct SpeedCard: View {
    let title: String
    let symbol: String
    let rate: String
    let sessionText: String
    let bootText: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(rate)
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                .lineLimit(1)
            Text(sessionText)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(bootText)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary.opacity(0.8))
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct TrafficSparkline: View {
    let rxValues: [Double]
    let txValues: [Double]
    let maxValue: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.5))
                    path.addLine(to: CGPoint(x: w, y: h * 0.5))
                }
                .stroke(Color.secondary.opacity(0.2), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))

                linePath(values: rxValues, width: w, height: h)
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))

                linePath(values: txValues, width: w, height: h)
                    .stroke(Color.orange.opacity(0.9), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func linePath(values: [Double], width: CGFloat, height: CGFloat) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        let stepX = width / CGFloat(values.count - 1)
        let denom = max(maxValue, 1)

        for (idx, val) in values.enumerated() {
            let x = CGFloat(idx) * stepX
            let normalized = min(max(val / denom, 0), 1)
            let y = height - (CGFloat(normalized) * (height - 2)) - 1
            if idx == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}

private struct LatencyBadge: View {
    let label: String
    let ms: Double?

    private var color: Color {
        guard let ms else { return .secondary }
        if ms >= 120 { return .red }
        if ms >= 60 { return .orange }
        return .green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(ms.map { String(format: "%.0f ms", $0) } ?? "-- ms")
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(color)
            Text("Ping")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
    }
}
