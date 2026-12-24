import SwiftUI
import AppKit

struct PowerPopoverView: View {
    @ObservedObject var monitor: PowerMonitor
    @ObservedObject private var settings = AppSettings.shared

    private var snap: PowerSnapshot { monitor.snapshot }

    private var displayedETA: String {
        if !snap.isExternalConnected {
            return settings.t("Tidak dicas", "Not charging")
        }
        if !snap.isCharging {
            return snap.batteryPercent >= 80
                ? settings.t("Ditahan / Penuh", "On Hold / Full")
                : settings.t("Tidak mengisi", "Not charging")
        }
        guard let mins = snap.avgTimeToFullMin, mins > 0 else {
            return settings.t("Menghitung...", "Calculating...")
        }
        let hours = mins / 60
        let rem = mins % 60
        if settings.language == .en {
            return hours > 0 ? "\(hours)h \(rem)m" : "\(rem) min"
        }
        return hours > 0 ? "\(hours)j \(rem)m" : "\(rem) mnt"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Label(
                    snap.isCharging ? settings.t("Mengisi Daya", "Charging") :
                        (snap.isExternalConnected ? settings.t("Tersambung", "Connected") : settings.t("Mode Baterai", "On Battery")),
                    systemImage: snap.isCharging ? "bolt.fill" :
                        (snap.isExternalConnected ? "powerplug.fill" : "battery.50")
                )
                .font(.headline)
                .foregroundStyle(snap.isCharging ? .green : .primary)

                Spacer()

                Text("\(snap.batteryPercent)%")
                    .font(.system(.headline, design: .monospaced))
            }

            Divider()

            // Telemetri input USB-C (total watt charger yang masuk ke Mac)
            VStack(alignment: .leading, spacing: 6) {
                Text(settings.t("Input Daya (USB-C)", "Power Input (USB-C)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    MetricBox(title: settings.t("Watt", "Watts"), value: String(format: "%.1f W", snap.systemPowerInW))
                    MetricBox(title: settings.t("Volt", "Volts"), value: String(format: "%.2f V", snap.systemVoltageInV))
                    MetricBox(title: settings.t("Ampere", "Amps"), value: String(format: "%.2f A", snap.systemCurrentInA))
                }
            }

            // Telemetri baterai & ETA
            VStack(alignment: .leading, spacing: 6) {
                Text(settings.t("Sel Baterai", "Battery Cell"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                InfoRow(label: settings.t("Daya", "Power"), value: String(format: "%+.2f W", snap.batteryWatts))
                InfoRow(
                    label: settings.t("Tegangan / Arus", "Voltage / Current"),
                    value: String(format: "%.2f V / %+.2f A", snap.batteryVoltageV, snap.batteryAmperageA)
                )
                InfoRow(label: settings.t("Beban sistem", "System Load"), value: String(format: "%.2f W", snap.systemLoadW))
                InfoRow(label: settings.t("Sisa Waktu", "Time Remaining"), value: displayedETA)

                if snap.etaSource == "Estimasi*" {
                    Text(
                        settings.t(
                            "*Perkiraan kasar; di atas 80% pengisian melambat.",
                            "*Rough estimate; charging slows down above 80%."
                        )
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }

            Divider()

            // Info Charger (AdapterDetails)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(settings.t("Info Charger", "Charger Info"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if snap.isAppleAdapter {
                        Text(settings.t("Original Apple", "Apple Original"))
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.green.opacity(0.18), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }

                if snap.isExternalConnected {
                    InfoRow(
                        label: "Vendor",
                        value: snap.adapterManufacturer ?? settings.t("Vendor Tidak Diketahui", "Unknown Vendor")
                    )
                    InfoRow(label: settings.t("Nama", "Name"), value: snap.adapterName ?? "-")
                    if let w = snap.adapterWatts {
                        let pdV = snap.adapterVoltageV.map { String(format: "%.1fV", $0) } ?? "-"
                        let pdA = snap.adapterCurrentA.map { String(format: "%.2fA", $0) } ?? "-"
                        InfoRow(label: settings.t("Rating PD", "PD Rating"), value: "\(w)W (\(pdV) / \(pdA))")
                    }
                    if let model = snap.adapterModel {
                        InfoRow(label: "Model", value: model)
                    }
                    if let serial = snap.adapterSerial {
                        InfoRow(label: "Serial", value: serial)
                    }
                } else {
                    Text(settings.t("Tidak ada charger yang terhubung.", "No charger connected."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack(spacing: 8) {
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
        .frame(width: 280)
    }
}

private struct MetricBox: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
