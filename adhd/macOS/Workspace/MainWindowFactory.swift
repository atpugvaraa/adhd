#if os(macOS)
import AppKit

/// Creates the persistent Workspace window and owns its AppKit window chrome.
@MainActor
enum MainWindowFactory {
    static let defaultSize = NSSize(width: 1100, height: 760)
    static let minimumSize = NSSize(width: 820, height: 520)

    static func makeWorkspaceWindow(
        model: WorkspaceModel,
        delegate: NSWindowDelegate?
    ) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [
                .titled,
                .closable,
                .miniaturizable,
                .resizable,
                .fullSizeContentView
            ],
            backing: .buffered,
            defer: false
        )

        window.title = "adhd Workspace"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // Empty unified toolbar, used only for titlebar metrics: AppKit then
        // seats the traffic lights at the standard inset instead of the corner.
        // ponytail: kept in full screen too; drop it there if it shows a band.
        window.toolbar = NSToolbar(identifier: "WorkspaceTitlebar")
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = minimumSize
        window.contentViewController = WorkspaceViewController(model: model)
        window.delegate = delegate
        window.center()
        return window
    }

    /// Reassert the intended content size after the hosting view's first layout pass.
    static func applyInitialFrame(to window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else {
            window.setContentSize(defaultSize)
            return
        }

        let available = screen.visibleFrame
        let size = NSSize(
            width: min(defaultSize.width, available.width),
            height: min(defaultSize.height, available.height)
        )
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(
            x: available.midX - size.width / 2,
            y: available.midY - size.height / 2
        ))
    }
}
#endif
