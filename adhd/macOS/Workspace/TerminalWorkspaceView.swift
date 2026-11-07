#if os(macOS)
import AppKit
import SwiftUI

/// Owns every terminal tab's Ghostty view for the tab's whole life.
///
/// SwiftUI rebuilds an NSViewRepresentable whenever its place in the hierarchy
/// changes (splitting a pane, switching tabs or sidebar rows), and tying the
/// shell to that view killed it on every rebuild. Here a shell ends only when
/// its tab is closed.
@MainActor
final class TerminalSurfaceStore {
    /// The shell asked to close (e.g. `exit`); the model closes that tab.
    var onCloseRequested: ((UUID) -> Void)?
    /// A tab's terminal became first responder (clicked or focused).
    var onFocused: ((UUID) -> Void)?
    private var views: [UUID: GhosttyTerminalView] = [:]

    func view(for tabID: UUID) -> GhosttyTerminalView {
        if let view = views[tabID] { return view }
        let view = GhosttyTerminalView(workingDirectory: NSHomeDirectory())
        view.onCloseRequested = { [weak self] in self?.onCloseRequested?(tabID) }
        view.onFocused = { [weak self] in self?.onFocused?(tabID) }
        views[tabID] = view
        return view
    }

    func close(_ tabID: UUID) {
        guard let view = views.removeValue(forKey: tabID) else { return }
        view.removeFromSuperview()
        view.shutdown()
    }
}

/// Hosts a stored terminal view. SwiftUI may create and drop these containers
/// freely; the terminal view just moves to whichever container is current.
struct TerminalSurfaceView: NSViewRepresentable {
    let view: GhosttyTerminalView
    /// This tab is the one being typed into; take first responder.
    let isFocused: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ container: NSView, context: Context) {
        if view.superview !== container {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        guard isFocused else { return }
        let view = view
        DispatchQueue.main.async {
            guard let window = view.window, window.firstResponder !== view else { return }
            window.makeFirstResponder(view)
        }
    }

    static func dismantleNSView(_ container: NSView, coordinator: ()) {
        // Only detach; the store keeps the view (and its shell) alive.
        container.subviews.forEach { $0.removeFromSuperview() }
    }
}
#endif
