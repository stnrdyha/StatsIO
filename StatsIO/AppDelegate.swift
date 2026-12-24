import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var netItem: NSStatusItem!
    private var sysItem: NSStatusItem!
    private var powerItem: NSStatusItem!
    private var fallbackItem: NSStatusItem!

    private let netPopover = NSPopover()
    private let sysPopover = NSPopover()
    private let powerPopover = NSPopover()

    private let settings = AppSettings.shared
    private lazy var settingsWindowController = SettingsWindowController(settings: settings)

    private let networkMonitor = NetworkMonitor()
    private let systemMonitor = SystemMonitor()
    private let powerMonitor = PowerMonitor()

    private var isNetRunning = false
    private var isSysRunning = false
    private var isPowerRunning = false
    private var lastExternalConnected = false
    private var cancellables = Set<AnyCancellable>()

    /// Ubah sementara ke `true` jika ingin menguji panel charging tanpa memasang kabel
    private let forceShowPowerItemForTesting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItems()
        setupPopovers()
        bindUpdates()
        applyVisibility(
            showNet: settings.showNetwork,
            showSys: settings.showSystem,
            showPower: settings.showPower,
            onlyWhenCharging: settings.powerOnlyWhenCharging
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        networkMonitor.stop()
        systemMonitor.stop()
        powerMonitor.stop()
    }

    private func setupStatusItems() {
            netItem = makeStatusItem(
                width: MenuBarRenderer.netWidth,
                initialImage: MenuBarRenderer.networkImage(upload: "0B", download: "0B"),
                action: #selector(toggleNet)
            )
            sysItem = makeStatusItem(
                width: MenuBarRenderer.sysWidth,
                initialImage: MenuBarRenderer.systemImage(
                    cpuPercent: "--%", cpuTemp: "--°",
                    gpuPercent: "--%", gpuTemp: "--°"
                ),
                action: #selector(toggleSys)
            )
            powerItem = makeStatusItem(
                width: MenuBarRenderer.powerWidth,
                initialImage: MenuBarRenderer.powerImage(
                    symbolName: "bolt.fill",
                    percentText: "--%",
                    wattsText: "--W"
                ),
                action: #selector(togglePower)
            )

            fallbackItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = fallbackItem.button {
                let icon = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "StatsIO Settings")
                icon?.isTemplate = true
                button.image = icon
                button.target = self
                button.action = #selector(openSettings)
            }
            fallbackItem.isVisible = false
        }

        private func makeStatusItem(width: CGFloat, initialImage: NSImage, action: Selector) -> NSStatusItem {
            let item = NSStatusBar.system.statusItem(withLength: width)
            if let button = item.button {
                button.title = ""
                button.imagePosition = .imageOnly
                button.imageScaling = .scaleNone
                button.image = initialImage
                button.target = self
                button.action = action
            }
            return item
        }

    private func setupPopovers() {
        configure(netPopover, rootView: NetworkPopoverView(monitor: networkMonitor))
        configure(sysPopover, rootView: SystemPopoverView(monitor: systemMonitor))
        configure(powerPopover, rootView: PowerPopoverView(monitor: powerMonitor))
    }

    private func configure<V: View>(_ popover: NSPopover, rootView: V) {
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: rootView)
    }

    private func bindUpdates() {
        networkMonitor.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in
                let up = NetworkFormat.compactRate(snap.uploadBytesPerSec)
                let down = NetworkFormat.compactRate(snap.downloadBytesPerSec)
                self?.netItem.button?.image = MenuBarRenderer.networkImage(upload: up, download: down)
            }
            .store(in: &cancellables)

        systemMonitor.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in
                let cpuPct = String(format: "%.0f%%", snap.cpuTotalPercent)
                let gpuPct = String(format: "%.0f%%", snap.gpuUtilizationPercent)
                let cpuT = snap.temperatures.cpuAvgC.map { String(format: "%.0f°", $0) } ?? "--°"
                let gpuT = snap.temperatures.gpuAvgC.map { String(format: "%.0f°", $0) } ?? "--°"
                self?.sysItem.button?.image = MenuBarRenderer.systemImage(
                    cpuPercent: cpuPct,
                    cpuTemp: cpuT,
                    gpuPercent: gpuPct,
                    gpuTemp: gpuT
                )
            }
            .store(in: &cancellables)

        powerMonitor.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in
                guard let self else { return }
                self.lastExternalConnected = snap.isExternalConnected
                self.applyVisibility(
                    showNet: self.settings.showNetwork,
                    showSys: self.settings.showSystem,
                    showPower: self.settings.showPower,
                    onlyWhenCharging: self.settings.powerOnlyWhenCharging
                )

                let symbol = snap.isCharging
                    ? "bolt.fill"
                    : (snap.isExternalConnected ? "powerplug.fill" : "battery.50")
                let percent = "\(snap.batteryPercent)%"
                let watts = String(format: "%.1fW", snap.displayWatts)
                self.powerItem.button?.image = MenuBarRenderer.powerImage(
                    symbolName: symbol,
                    percentText: percent,
                    wattsText: watts
                )
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            settings.$showNetwork,
            settings.$showSystem,
            settings.$showPower,
            settings.$powerOnlyWhenCharging
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] showNet, showSys, showPower, onlyWhenCharging in
            self?.applyVisibility(
                showNet: showNet,
                showSys: showSys,
                showPower: showPower,
                onlyWhenCharging: onlyWhenCharging
            )
        }
        .store(in: &cancellables)

        settings.$language
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.settingsWindowController.updateTitle()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .openStatsIOSettings)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.openSettings()
            }
            .store(in: &cancellables)
    }

    private func applyVisibility(
        showNet: Bool,
        showSys: Bool,
        showPower: Bool,
        onlyWhenCharging: Bool
    ) {
        let shouldShowPower = showPower && (
            forceShowPowerItemForTesting || !onlyWhenCharging || lastExternalConnected
        )

        let shouldShowFallback = (!showNet && !showSys && !shouldShowPower)

        if netItem.isVisible != showNet { netItem.isVisible = showNet }
        if sysItem.isVisible != showSys { sysItem.isVisible = showSys }
        if powerItem.isVisible != shouldShowPower { powerItem.isVisible = shouldShowPower }
        if fallbackItem.isVisible != shouldShowFallback { fallbackItem.isVisible = shouldShowFallback }

        if !showNet && netPopover.isShown { netPopover.performClose(nil) }
        if !showSys && sysPopover.isShown { sysPopover.performClose(nil) }
        if !shouldShowPower && powerPopover.isShown { powerPopover.performClose(nil) }

        syncMonitor(
            running: &isNetRunning,
            shouldRun: showNet,
            start: { networkMonitor.start(interval: 2.0) },
            stop: { networkMonitor.stop() }
        )
        syncMonitor(
            running: &isSysRunning,
            shouldRun: showSys,
            start: { systemMonitor.start(interval: 2.0) },
            stop: { systemMonitor.stop() }
        )
        // PowerMonitor tetap berjalan jika showPower aktif agar langsung mendeteksi saat charger dicolok
        syncMonitor(
            running: &isPowerRunning,
            shouldRun: showPower,
            start: { powerMonitor.start(interval: 2.0) },
            stop: { powerMonitor.stop() }
        )
    }

    private func syncMonitor(
        running: inout Bool,
        shouldRun: Bool,
        start: () -> Void,
        stop: () -> Void
    ) {
        if shouldRun && !running {
            start()
            running = true
        } else if !shouldRun && running {
            stop()
            running = false
        }
    }

    @objc private func toggleNet() { toggle(netPopover, from: netItem) }
    @objc private func toggleSys() { toggle(sysPopover, from: sysItem) }
    @objc private func togglePower() { toggle(powerPopover, from: powerItem) }

    @objc private func openSettings() {
        [netPopover, sysPopover, powerPopover].forEach { $0.performClose(nil) }
        DispatchQueue.main.async { [weak self] in
            self?.settingsWindowController.show()
        }
    }

    private func toggle(_ target: NSPopover, from item: NSStatusItem) {
        guard let button = item.button else { return }
        if target.isShown {
            target.performClose(nil)
        } else {
            [netPopover, sysPopover, powerPopover].forEach { $0.performClose(nil) }
            target.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            target.contentViewController?.view.window?.makeKey()
        }
    }
}
