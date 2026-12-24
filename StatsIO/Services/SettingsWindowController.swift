import AppKit
import SwiftUI

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show() {
        if window == nil {
            let view = SettingsView(settings: settings) { [weak self] in
                self?.window?.close()
            }
            let hosting = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: hosting)
            win.styleMask = [.titled, .closable]
            win.isReleasedWhenClosed = false
            win.level = .floating
            win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            win.delegate = self
            win.center()
            self.window = win
        }

        guard let window else { return }
        settings.refreshLaunchAtLoginStatus()
        updateTitle()
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    
    func updateTitle() {
        let newTitle = settings.t("Pengaturan StatsIO", "StatsIO Settings")
        if window?.title != newTitle {
            window?.title = newTitle
        }
    }
}
