#if os(macOS)
import AppKit
import Foundation
import GhosttyKit

/// Owns the process-wide libghostty app. A Workspace view owns its own surface;
/// this runtime stays alive if that window closes and is shut down with the app.
@MainActor
final class GhosttyRuntime {
    static let shared = GhosttyRuntime()

    nonisolated(unsafe) private(set) var app: ghostty_app_t?
    private var config: ghostty_config_t?
    private var observers: [NSObjectProtocol] = []
    nonisolated private let tickLock = NSLock()
    nonisolated(unsafe) private var tickIsQueued = false

    private init() {}

    func ensureStarted() -> Bool {
        guard app == nil else { return true }

        let timer = PerfLog.start("ghostty-runtime-start")
        defer { PerfLog.end(timer) }
        PerfLog.mark("ghostty-runtime-initializing")

        if let resourceURL = Bundle.main.resourceURL?.appendingPathComponent("ghostty", isDirectory: true),
           FileManager.default.fileExists(atPath: resourceURL.path) {
            setenv("GHOSTTY_RESOURCES_DIR", resourceURL.path, 1)
        } else {
            PerfLog.warning("Ghostty resources are missing from the app bundle")
        }

        guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
            PerfLog.error("Ghostty initialization failed")
            return false
        }

        let config = ghostty_config_new()
        guard let config else {
            PerfLog.error("Ghostty could not allocate configuration")
            return false
        }
        ghostty_config_load_default_files(config)
        ghostty_config_load_recursive_files(config)
        ghostty_config_finalize(config)
        self.config = config

        var runtimeConfig = ghostty_runtime_config_s()
        runtimeConfig.userdata = Unmanaged.passUnretained(self).toOpaque()
        runtimeConfig.wakeup_cb = { userdata in
            guard let userdata else { return }
            Unmanaged<GhosttyRuntime>.fromOpaque(userdata).takeUnretainedValue().scheduleTick()
        }
        // Ghostty's embedded runtime requires an action callback. Leaving this
        // function pointer nil can fault while the first surface is initialized.
        runtimeConfig.action_cb = { _, _, action in
            PerfLog.debug("Ignoring unsupported Ghostty action: \(action.tag)")
            return false
        }
        runtimeConfig.read_clipboard_cb = { userdata, location, state, _, _, _ in
            guard location == GHOSTTY_CLIPBOARD_STANDARD, let userdata else {
                return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
            }
            let view = Unmanaged<GhosttyTerminalView>.fromOpaque(userdata).takeUnretainedValue()
            Task { @MainActor [weak view] in
                view?.completeClipboardRead(state: state)
            }
            return GHOSTTY_CLIPBOARD_READ_STARTED
        }
        // This first terminal slice has no clipboard permission prompt yet.
        // Provide Ghostty's required callback and safely deny reads that need
        // explicit confirmation instead of leaving a null function pointer.
        runtimeConfig.confirm_read_clipboard_cb = { userdata, _, state, _ in
            guard let userdata else { return }
            let view = Unmanaged<GhosttyTerminalView>.fromOpaque(userdata).takeUnretainedValue()
            guard let surface = view.surface else { return }
            ghostty_surface_deny_clipboard_request(surface, state)
        }
        runtimeConfig.write_clipboard_cb = { _, location, items, count, _ in
            guard location == GHOSTTY_CLIPBOARD_STANDARD, let items, count > 0 else { return }
            var copiedText: String?
            for index in 0..<count {
                let item = items[index]
                guard let mime = item.mime, String(cString: mime).hasPrefix("text/"),
                      let data = item.data else { continue }
                copiedText = String(
                    data: Data(bytes: data, count: Int(item.len)),
                    encoding: .utf8
                )
                if copiedText != nil { break }
            }
            guard let copiedText else { return }
            Task { @MainActor in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copiedText, forType: .string)
            }
        }
        runtimeConfig.close_surface_cb = { userdata, _ in
            guard let userdata else { return }
            let view = Unmanaged<GhosttyTerminalView>.fromOpaque(userdata).takeUnretainedValue()
            // Close only this terminal's tab, never the whole Workspace window.
            Task { @MainActor [weak view] in
                view?.onCloseRequested?()
            }
        }

        guard let app = ghostty_app_new(&runtimeConfig, config) else {
            ghostty_config_free(config)
            self.config = nil
            PerfLog.error("Ghostty could not create its app runtime")
            return false
        }
        self.app = app
        ghostty_app_set_focus(app, NSApp.isActive)
        installFocusObservers()
        PerfLog.mark("ghostty-runtime-started")
        return true
    }

    func shutdown() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if let app {
            ghostty_app_free(app)
            self.app = nil
        }
        if let config {
            ghostty_config_free(config)
            self.config = nil
        }
        PerfLog.mark("ghostty-runtime-shutdown")
    }

    private func installFocusObservers() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let app = self?.app else { return }
            ghostty_app_set_focus(app, true)
        })
        observers.append(center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let app = self?.app else { return }
            ghostty_app_set_focus(app, false)
        })
        observers.append(center.addObserver(
            forName: NSTextInputContext.keyboardSelectionDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let app = self?.app else { return }
            ghostty_app_keyboard_changed(app)
        })
    }

    nonisolated private func clearTickQueuedFlag() {
        tickLock.lock()
        tickIsQueued = false
        tickLock.unlock()
    }

    nonisolated private func scheduleTick() {
        tickLock.lock()
        let alreadyQueued = tickIsQueued
        tickIsQueued = true
        tickLock.unlock()
        guard !alreadyQueued else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }
            clearTickQueuedFlag()
            if let app { ghostty_app_tick(app) }
        }
    }
}
#endif
