/*
Purpose: Planned home for NSApplicationDelegate lifecycle callbacks.
Current state: AppDelegate is currently declared in adhd/adhdApp.swift.
Plan:
- Move the declaration here only when the entry-point cleanup is intentional.
- Retain the main window controller and coordinate launch/termination behavior.
- Keep view layout and feature rules out of the delegate.
Learning goal: Learn the AppKit delegate lifecycle and object ownership.
*/

#if os(macOS)
import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// A nonactivating notch panel may become key for text input, without becoming a main window.
private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var launchAtLoginItem: NSMenuItem?
    private var workspaceWindowController: NSWindowController?
    private var workspaceRequestObserver: NSObjectProtocol?
    private var browserRequestObserver: NSObjectProtocol?
    private let workspaceModel = WorkspaceModel()
    private var notchPanel: NSPanel?
    private let notchInteraction = NotchInteractionModel()
    private var searchHotKey: EventHotKeyRef?
    private var hotKeyEventHandler: EventHandlerRef?
    private var fileDragMonitors: [Any] = []
    private var dragPasteboardChangeCount = -1
    private var didLogCurrentDrag = false
    /// Set only by "Quit adhd"; other quit requests just close the Workspace.
    private var isExplicitQuit = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        CalculatorCheck.run()
        ConverterCheck.run()
        ThoughtDecodingCheck.run()
        #endif
        ClipboardHistoryStore.shared.start()
        configureApplicationMenu()
        configureMenuBarItem()
        workspaceRequestObserver = NotificationCenter.default.addObserver(
            forName: .adhdOpenWorkspaceRequested,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let wantsBrowser = notification.object as? String == "browser"
            MainActor.assumeIsolated {
                if wantsBrowser { self?.workspaceModel.showBrowser() }
                self?.openWorkspace(nil)
            }
        }
        browserRequestObserver = NotificationCenter.default.addObserver(
            forName: .adhdOpenBrowserURLRequested,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let url = notification.object as? URL else { return }
            MainActor.assumeIsolated {
                self?.openBrowser(url)
            }
        }
        
        guard let screen = NSScreen.screens.first(where: { screen in
            screen.safeAreaInsets.top > 0
        }) ?? NSScreen.main else { return }
        
        let size = NSSize(
            width: NotchLayoutMetrics.compactSize.width,
            height: screen.safeAreaInsets.top
        )
        let panelSize = NSSize(
            width: NotchLayoutMetrics.expandedPanelWidth,
            height: size.height + 180
        )

        let panelRect = NSRect(
            x: screen.frame.midX - panelSize.width / 2,
            y: screen.frame.maxY - panelSize.height,
            width: panelSize.width,
            height: panelSize.height
        )
        
        let panel = NotchPanel(
            contentRect: panelRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        // Stationary keeps it in place for Show Desktop / Mission Control;
        // full-screen auxiliary shows it over full-screen apps; ignoresCycle
        // keeps it out of ⌘` window cycling.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        // No AppKit fade on order out/in: handing the keyboard back reorders the
        // panel, and the default fade hid the SwiftUI collapse animation.
        panel.animationBehavior = .none

        notchInteraction.onFocusRequested = { [weak panel] in
            panel?.makeKey()
        }
        notchInteraction.onFocusReleased = { [weak panel] in
            // A nonactivating panel never activated adhd, so ordering it out
            // hands key status back to the app underneath; then show it again.
            guard let panel, panel.isKeyWindow else { return }
            panel.orderOut(nil)
            panel.orderFrontRegardless()
            PerfLog.mark("notch-focus-released")
        }

        let notchSurface = NSHostingView(rootView: NotchSurfaceView(interaction: notchInteraction))
        notchSurface.frame = NSRect(origin: .zero, size: panelSize)
        panel.contentView = notchSurface
        
        notchPanel = panel
        panel.orderFrontRegardless()
        registerSearchHotKey()
        startFileDragMonitoring(near: panelRect, on: screen)
    }

    /// The collapsed notch takes no hits, so a file dragged to the top edge
    /// would land on Mission Control instead. Watch drags globally and open the
    /// notch's drop zones once a file drag enters the panel's area.
    /// (Same approach as boring.notch's DragDetector; written independently.)
    private func startFileDragMonitoring(near region: NSRect, on screen: NSScreen) {
        let pasteboard = NSPasteboard(name: .drag)
        let handlers: [(NSEvent.EventTypeMask, @MainActor () -> Void)] = [
            (.leftMouseDown, { [weak self] in
                self?.dragPasteboardChangeCount = pasteboard.changeCount
                self?.didLogCurrentDrag = false
            }),
            (.leftMouseDragged, { [weak self] in
                guard let self, pasteboard.changeCount != dragPasteboardChangeCount else { return }
                let hasFile = pasteboard.types?.contains(.fileURL) == true
                if !didLogCurrentDrag {
                    // Once per drag: shows whether the detector sees it at all.
                    didLogCurrentDrag = true
                    PerfLog.mark("notch-drag-seen file=\(hasFile) types=\(pasteboard.types?.map(\.rawValue).prefix(4).joined(separator: ",") ?? "nil")")
                }
                guard hasFile else { return }
                let location = NSEvent.mouseLocation
                let isNear = region.contains(location)
                notchInteraction.setFileDragNearNotch(isNear)
                // macOS opens Mission Control when a drag lingers in the menu-bar
                // band, and the notch sits in that band. Over the notch only, keep
                // the pointer on the open notch just below the band (measured:
                // ~50pt from the top never triggers it; ~10pt always does).
                let floorY = screen.visibleFrame.maxY - 13
                if isNear, location.y > floorY {
                    let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.maxY
                    CGWarpMouseCursorPosition(CGPoint(x: location.x, y: primaryHeight - floorY))
                    CGAssociateMouseAndMouseCursorPosition(1)
                }
            }),
            (.leftMouseUp, { [weak self] in
                self?.notchInteraction.setFileDragNearNotch(false)
            })
        ]
        fileDragMonitors = handlers.compactMap { mask, handler in
            NSEvent.addGlobalMonitorForEvents(matching: mask) { _ in
                MainActor.assumeIsolated { handler() }
            }
        }
        PerfLog.mark("notch-drag-monitors-installed count=\(fileDragMonitors.count) region=\(region)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let workspaceRequestObserver {
            NotificationCenter.default.removeObserver(workspaceRequestObserver)
            self.workspaceRequestObserver = nil
        }
        if let browserRequestObserver {
            NotificationCenter.default.removeObserver(browserRequestObserver)
            self.browserRequestObserver = nil
        }
        if let searchHotKey {
            UnregisterEventHotKey(searchHotKey)
            self.searchHotKey = nil
        }
        if let hotKeyEventHandler {
            RemoveEventHandler(hotKeyEventHandler)
            self.hotKeyEventHandler = nil
        }
        fileDragMonitors.forEach(NSEvent.removeMonitor)
        fileDragMonitors.removeAll()
        // No GhosttyRuntime.shutdown() here: terminal surfaces are still alive at
        // quit, and freeing the app under them crashed (EXC_BAD_ACCESS in
        // ghostty_app_free). The process is exiting; the OS reclaims it all.
    }

    private func registerSearchHotKey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed)
        )
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return 0 }
                let delegate = Unmanaged<AppDelegate>
                    .fromOpaque(userData)
                    .takeUnretainedValue()
                DispatchQueue.main.async {
                    delegate.toggleSearchFromHotKey()
                }
                return 0
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &hotKeyEventHandler
        )

        guard handlerStatus == 0 else {
            PerfLog.warning("Could not install the ⌘Space event handler (status \(handlerStatus))")
            return
        }

        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = 0x61646864 // "adhd"
        hotKeyID.id = 1

        let registrationStatus = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(cmdKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &searchHotKey
        )

        guard registrationStatus == 0 else {
            PerfLog.warning("Could not register ⌘Space (status \(registrationStatus)); it may be reserved by Spotlight")
            if let hotKeyEventHandler {
                RemoveEventHandler(hotKeyEventHandler)
                self.hotKeyEventHandler = nil
            }
            return
        }

        PerfLog.info("Registered ⌘Space to focus notch search")
    }

    private func toggleSearchFromHotKey() {
        guard let notchPanel else { return }
        notchPanel.orderFrontRegardless()
        // No NSApp.activate: the nonactivating panel takes typing on its own,
        // and the previous app keeps its activation for when the notch closes.
        notchInteraction.toggleFromHotKey()
    }

    private func configureMenuBarItem() {
        let item = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.squareLength
        )

        item.button?.image = NSImage(
            systemSymbolName: "sparkle",
            accessibilityDescription: "adhd"
        )

        let menu = NSMenu()
        let launchItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin(_:)),
            keyEquivalent: ""
        )
        launchItem.target = self
        menu.addItem(launchItem)
        launchAtLoginItem = launchItem
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Quit adhd",
            action: #selector(quitApp(_:)),
            keyEquivalent: "q"
        ))
        // Refresh the checkmark from the system each time the menu opens.
        menu.delegate = self

        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        launchAtLoginItem?.state = switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .mixed
        default: .off
        }
    }

    @objc private func toggleLaunchAtLogin(_ sender: Any?) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
                PerfLog.mark("launch-at-login-disabled")
            } else {
                try service.register()
                PerfLog.mark("launch-at-login-enabled status=\(service.status.rawValue)")
            }
        } catch {
            PerfLog.error("Launch at Login change failed: \(error.localizedDescription)")
        }
        // macOS may hold a new login item for the user's approval.
        if service.status == .requiresApproval {
            PerfLog.warning("Launch at Login needs approval in System Settings > Login Items")
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func configureApplicationMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        appMenuItem.title = "adhd"
        let appMenu = NSMenu(title: "adhd")
        // ⌘Q only puts the Workspace away; the notch keeps running.
        // Quitting for real is ⌥⌘Q here or "Quit adhd" in the menu-bar item.
        let closeWorkspaceItem = NSMenuItem(
            title: "Close Workspace",
            action: #selector(closeWorkspace(_:)),
            keyEquivalent: "q"
        )
        closeWorkspaceItem.target = self
        appMenu.addItem(closeWorkspaceItem)
        let quitItem = NSMenuItem(
            title: "Quit adhd",
            action: #selector(quitApp(_:)),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        fileMenuItem.title = "File"
        let fileMenu = NSMenu(title: "File")
        let newTabItem = NSMenuItem(
            title: "New Tab",
            action: #selector(createWorkspaceTab(_:)),
            keyEquivalent: "t"
        )
        newTabItem.target = self
        fileMenu.addItem(newTabItem)
        let closeTabItem = NSMenuItem(
            title: "Close Tab",
            action: #selector(closeWorkspaceTab(_:)),
            keyEquivalent: "w"
        )
        closeTabItem.target = self
        fileMenu.addItem(closeTabItem)
        // cmux-style terminal multiplexing: ⌘N new workspace row, ⌘D / ⇧⌘D
        // split the focused pane, ⇧⌘] / ⇧⌘[ cycle the pane's tabs.
        let terminalItems: [(String, Selector, String, NSEvent.ModifierFlags)] = [
            ("New Terminal Workspace", #selector(newTerminalWorkspace(_:)), "n", [.command]),
            ("Split Right", #selector(splitTerminalRight(_:)), "d", [.command]),
            ("Split Down", #selector(splitTerminalDown(_:)), "d", [.command, .shift]),
            ("Next Tab", #selector(nextTerminalTab(_:)), "]", [.command, .shift]),
            ("Previous Tab", #selector(previousTerminalTab(_:)), "[", [.command, .shift])
        ]
        fileMenu.addItem(.separator())
        for (title, action, key, modifiers) in terminalItems {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
            fileMenu.addItem(item)
        }
        let searchWorkspaceItem = NSMenuItem(
            title: "Search Workspace",
            action: #selector(toggleWorkspacePalette(_:)),
            keyEquivalent: "k"
        )
        searchWorkspaceItem.target = self
        fileMenu.addItem(searchWorkspaceItem)
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let windowMenuItem = NSMenuItem()
        windowMenuItem.title = "Window"
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(
            title: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))
        windowMenu.addItem(NSMenuItem(
            title: "Zoom",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        ))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
    
    @objc private func openWorkspace(_ sender: Any?) {
        PerfLog.mark("workspace-open-requested")
        if let workspaceWindowController {
            workspaceWindowController.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            workspaceWindowController.window?.makeKeyAndOrderFront(nil)
            PerfLog.mark("workspace-existing-window-shown")
            return
        }

        NSApp.setActivationPolicy(.regular)

        PerfLog.mark("workspace-window-creating-content")
        let window = MainWindowFactory.makeWorkspaceWindow(
            model: workspaceModel,
            delegate: self
        )
        PerfLog.mark("workspace-window-content-created")

        let controller = NSWindowController(window: window)
        workspaceWindowController = controller
        controller.showWindow(nil)
        MainWindowFactory.applyInitialFrame(to: window)

        NSApp.activate(ignoringOtherApps: true)
        PerfLog.mark("workspace-window-shown")
    }

    private func openBrowser(_ url: URL) {
        workspaceModel.showBrowser(url)
        openWorkspace(nil)
    }

    @objc private func createWorkspaceTab(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }
        if workspaceModel.destination == .browser {
            workspaceModel.addBrowserTab()
        } else {
            workspaceModel.newTerminalTab()
        }
    }

    @objc private func newTerminalWorkspace(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }
        workspaceModel.newTerminalWorkspace()
    }

    @objc private func splitTerminalRight(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }
        workspaceModel.splitFocusedPane(.right)
    }

    @objc private func splitTerminalDown(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }
        workspaceModel.splitFocusedPane(.down)
    }

    @objc private func nextTerminalTab(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }
        workspaceModel.cycleTerminalTab(by: 1)
    }

    @objc private func previousTerminalTab(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }
        workspaceModel.cycleTerminalTab(by: -1)
    }

    @objc private func closeWorkspaceTab(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }

        // Nothing left to close on the current side: ⌘W closes the Workspace
        // window, as in any tabbed Mac app.
        switch workspaceModel.destination {
        case .terminal:
            if !workspaceModel.closeFocusedTerminalTab() {
                workspaceWindowController?.window?.performClose(nil)
            }
        case .browser:
            if let tab = workspaceModel.focusedBrowserTab {
                workspaceModel.closeBrowserTab(tab)
            } else {
                workspaceWindowController?.window?.performClose(nil)
            }
        }
    }

    @objc private func toggleWorkspacePalette(_ sender: Any?) {
        guard workspaceWindowController?.window?.isKeyWindow == true else { return }
        workspaceModel.togglePalette()
    }

    @objc private func quitApp(_ sender: Any?) {
        isExplicitQuit = true
        NSApp.terminate(nil)
    }

    /// Every quit lands here, including ones that skip our menu (a quit Apple
    /// Event from AppleScript, the Dock, or tools like Vorssaint that intercept
    /// ⌘Q). With a Workspace open, quitting only puts the Workspace away.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isExplicitQuit || isSessionEnding || workspaceWindowController?.window?.isVisible != true {
            return .terminateNow
        }
        PerfLog.mark("workspace-closed-instead-of-quit")
        workspaceWindowController?.window?.close()
        return .terminateCancel
    }

    /// Logout, restart and shutdown send a quit event carrying a reason; never block those.
    private var isSessionEnding: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication,
              let reason = event.attributeDescriptor(forKeyword: kAEQuitReason)?.typeCodeValue
        else { return false }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAEShowShutdownDialog,
                kAERestart, kAEShutDown].contains(reason)
    }

    @objc private func closeWorkspace(_ sender: Any?) {
        PerfLog.mark("workspace-close-requested-cmd-q")
        workspaceWindowController?.window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard
            let window = notification.object as? NSWindow,
            window === workspaceWindowController?.window
        else {
            return
        }

        workspaceWindowController = nil
        NSApp.setActivationPolicy(.accessory)
    }
}
#endif

#if canImport(HotSwiftUI)
@_exported import HotSwiftUI
#elseif canImport(Inject)
@_exported import Inject
#else
// This code can be found in the Swift package:
// https://github.com/johnno1962/HotSwiftUI or
// https://github.com/krzysztofzablocki/Inject

#if DEBUG
import Combine

public class InjectionObserver: ObservableObject {
    public static let shared = InjectionObserver()
    @Published var injectionNumber = 0
    var cancellable: AnyCancellable? = nil
    let publisher = PassthroughSubject<Void, Never>()
    init() {
        cancellable = NotificationCenter.default.publisher(for:
            Notification.Name("INJECTION_BUNDLE_NOTIFICATION"))
            .sink { [weak self] change in
            self?.injectionNumber += 1
            self?.publisher.send()
        }
    }
}

extension SwiftUI.View {
    public func eraseToAnyView() -> some SwiftUI.View {
        return AnyView(self)
    }
    public func enableInjection() -> some SwiftUI.View {
        return eraseToAnyView()
    }
    public func onInjection(bumpState: @escaping () -> ()) -> some SwiftUI.View {
        return self
            .onReceive(InjectionObserver.shared.publisher, perform: bumpState)
            .eraseToAnyView()
    }
}

@available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.0, *)
@propertyWrapper
public struct ObserveInjection: DynamicProperty {
    @ObservedObject private var iO = InjectionObserver.shared
    public init() {}
    public private(set) var wrappedValue: Int {
        get {0} set {}
    }
}
#else
extension SwiftUI.View {
    @inline(__always)
    public func eraseToAnyView() -> some SwiftUI.View { return self }
    @inline(__always)
    public func enableInjection() -> some SwiftUI.View { return self }
    @inline(__always)
    public func onInjection(bumpState: @escaping () -> ()) -> some SwiftUI.View {
        return self
    }
}

@available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.0, *)
@propertyWrapper
public struct ObserveInjection {
    public init() {}
    public private(set) var wrappedValue: Int {
        get {0} set {}
    }
}
#endif
#endif
