import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    var onClose: (() -> Void)? = nil

    private func deferredBinding<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<AppSettings, T>
    ) -> Binding<T> {
        let store = settings
        return Binding(
            get: { store[keyPath: keyPath] },
            set: { newValue in
                guard store[keyPath: keyPath] != newValue else { return }
                DispatchQueue.main.async {
                    if store[keyPath: keyPath] != newValue {
                        store[keyPath: keyPath] = newValue
                    }
                }
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        let store = settings
        return Binding(
            get: { store.launchAtLogin },
            set: { newValue in
                guard store.launchAtLogin != newValue else { return }
                DispatchQueue.main.async {
                    store.setLaunchAtLogin(newValue)
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Bagian Toggle Item Menu Bar
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t("Item Menu Bar", "Menu Bar Items"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 9) {
                    SettingsToggleRow(
                        title: settings.t("Jaringan (Kecepatan & Wi-Fi)", "Network (Speed & Wi-Fi)"),
                        isOn: deferredBinding(\.showNetwork)
                    )
                    Divider()
                    SettingsToggleRow(
                        title: settings.t("Sistem (CPU, GPU & Suhu)", "System (CPU, GPU & Temp)"),
                        isOn: deferredBinding(\.showSystem)
                    )
                    Divider()
                    SettingsToggleRow(
                        title: settings.t("Daya (Baterai & Charging)", "Power (Battery & Charging)"),
                        isOn: deferredBinding(\.showPower)
                    )
                    SettingsToggleRow(
                        title: settings.t("Tampilkan daya hanya saat charging", "Show power only while charging"),
                        isOn: deferredBinding(\.powerOnlyWhenCharging)
                    )
                    .padding(.leading, 14)
                    .opacity(settings.showPower ? 1.0 : 0.45)
                    .disabled(!settings.showPower)
                }
                .padding(11)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))

                if settings.allDisabled {
                    Text(
                        settings.t(
                            "Semua item disembunyikan. Ikon roda gigi sementara ditampilkan di menu bar agar pengaturan tetap bisa dibuka.",
                            "All items are hidden. A temporary gear icon stays in the menu bar so you can reopen Settings."
                        )
                    )
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Bagian Umum (Launch at Login)
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t("Umum", "General"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 7) {
                    SettingsToggleRow(
                        title: settings.t("Jalankan saat Login", "Launch at Login"),
                        isOn: launchAtLoginBinding
                    )

                    if settings.launchAtLoginNeedsApproval {
                        HStack(spacing: 8) {
                            Text(
                                settings.t(
                                    "Perlu izin di Pengaturan Sistem (Login Items).",
                                    "Approval needed in System Settings (Login Items)."
                                )
                            )
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)

                            Spacer()

                            Button(settings.t("Buka", "Open")) {
                                settings.openLoginItemsSettings()
                            }
                            .controlSize(.mini)
                        }
                    }

                    if let errorMsg = settings.launchAtLoginError {
                        Text(errorMsg)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(11)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }

            // Bagian Pilihan Bahasa
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t("Bahasa", "Language"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack {
                    Text(settings.t("Bahasa Antarmuka", "Interface Language"))
                        .font(.callout)
                    Spacer()
                    Picker("", selection: deferredBinding(\.language)) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                .padding(11)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }

            Divider()

            HStack {
                Text(settings.t("Diterapkan langsung tanpa restart.", "Applied immediately without restart."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(settings.t("Tutup", "Close")) {
                    onClose?()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 370)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Text(title)
                .font(.callout)
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}
