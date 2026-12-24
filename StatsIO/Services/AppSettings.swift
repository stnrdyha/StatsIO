import Foundation
import Combine
import ServiceManagement

enum AppLanguage: String, CaseIterable, Identifiable {
    case id = "id"
    case en = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .id: return "Indonesia"
        case .en: return "English"
        }
    }
}

extension Notification.Name {
    static let openStatsIOSettings = Notification.Name("com.statsio.openSettings")
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let showNetwork = "statsio.showNetwork"
        static let showSystem = "statsio.showSystem"
        static let showPower = "statsio.showPower"
        static let powerOnlyWhenCharging = "statsio.powerOnlyWhenCharging"
        static let language = "statsio.language"
    }

    @Published var showNetwork: Bool {
        didSet { defaults.set(showNetwork, forKey: Keys.showNetwork) }
    }

    @Published var showSystem: Bool {
        didSet { defaults.set(showSystem, forKey: Keys.showSystem) }
    }

    @Published var showPower: Bool {
        didSet { defaults.set(showPower, forKey: Keys.showPower) }
    }

    @Published var powerOnlyWhenCharging: Bool {
        didSet { defaults.set(powerOnlyWhenCharging, forKey: Keys.powerOnlyWhenCharging) }
    }

    @Published var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: Keys.language) }
    }

    @Published private(set) var launchAtLogin: Bool = false
    @Published private(set) var launchAtLoginNeedsApproval: Bool = false
    @Published private(set) var launchAtLoginError: String? = nil

    var allDisabled: Bool {
        !showNetwork && !showSystem && !showPower
    }

    private init() {
        self.showNetwork = defaults.object(forKey: Keys.showNetwork) as? Bool ?? true
        self.showSystem = defaults.object(forKey: Keys.showSystem) as? Bool ?? true
        self.showPower = defaults.object(forKey: Keys.showPower) as? Bool ?? true
        self.powerOnlyWhenCharging = defaults.object(forKey: Keys.powerOnlyWhenCharging) as? Bool ?? true

        if let raw = defaults.string(forKey: Keys.language),
           let saved = AppLanguage(rawValue: raw) {
            self.language = saved
        } else {
            self.language = .id
        }

        refreshLaunchAtLoginStatus()
    }

    func refreshLaunchAtLoginStatus() {
        if #available(macOS 13.0, *) {
            let status = SMAppService.mainApp.status
            launchAtLogin = (status == .enabled || status == .requiresApproval)
            launchAtLoginNeedsApproval = (status == .requiresApproval)
            launchAtLoginError = nil
        } else {
            launchAtLogin = false
            launchAtLoginNeedsApproval = false
            launchAtLoginError = t(
                "Memerlukan macOS 13 Ventura atau lebih baru.",
                "Requires macOS 13 Ventura or newer."
            )
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard #available(macOS 13.0, *) else {
            launchAtLoginError = t(
                "Memerlukan macOS 13 Ventura atau lebih baru.",
                "Requires macOS 13 Ventura or newer."
            )
            return
        }

        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                let current = SMAppService.mainApp.status
                if current == .enabled || current == .requiresApproval {
                    try SMAppService.mainApp.unregister()
                }
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }

        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled || status == .requiresApproval)
        launchAtLoginNeedsApproval = (status == .requiresApproval)
    }

    func openLoginItemsSettings() {
        if #available(macOS 13.0, *) {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    /// Pilih teks Indonesia atau English secara instan
    func t(_ indonesian: String, _ english: String) -> String {
        language == .id ? indonesian : english
    }

    func localizedConnectionType(_ raw: String) -> String {
        switch raw {
        case "Memeriksa...": return t("Memeriksa...", "Checking...")
        case "Terputus": return t("Terputus", "Disconnected")
        case "Seluler": return t("Seluler", "Cellular")
        default: return raw
        }
    }
}
