#if os(macOS)
import AppKit
import GhosttyKit

/// One native rendering/input surface. libghostty owns the terminal process;
/// this NSView owns the surface handle and forwards AppKit events to it.
@MainActor
final class GhosttyTerminalView: NSView, NSTextInputClient {
    nonisolated(unsafe) private(set) var surface: ghostty_surface_t?
    private var markedText = NSMutableAttributedString()
    private var pendingKeyEvent: NSEvent?
    private var textWasInserted = false
    private var didAttachToWindow = false
    private var failureLabel: NSTextField?
    /// The shell asked to close its surface (e.g. `exit`).
    var onCloseRequested: (() -> Void)?
    /// This terminal became first responder.
    var onFocused: (() -> Void)?

    init(workingDirectory: String = NSHomeDirectory()) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.035, alpha: 1).cgColor
        createSurface(workingDirectory: workingDirectory)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func createSurface(workingDirectory: String) {
        PerfLog.mark("ghostty-terminal-surface-creating")
        guard GhosttyRuntime.shared.ensureStarted(),
              let app = GhosttyRuntime.shared.app else {
            showFailure("Ghostty could not start. Check the local GhosttyKit setup and bundled resources.")
            return
        }

        var config = ghostty_surface_config_new()
        config.platform_tag = GHOSTTY_PLATFORM_MACOS
        config.platform = ghostty_platform_u(
            macos: ghostty_platform_macos_s(nsview: Unmanaged.passUnretained(self).toOpaque())
        )
        config.userdata = Unmanaged.passUnretained(self).toOpaque()
        config.scale_factor = Double(NSScreen.main?.backingScaleFactor ?? 2)
        let expandedPath = (workingDirectory as NSString).expandingTildeInPath
        expandedPath.withCString { path in
            config.working_directory = path
            surface = ghostty_surface_new(app, &config)
        }

        guard surface != nil else {
            PerfLog.error("Ghostty could not create the Workspace terminal surface")
            showFailure("Ghostty could not create a terminal surface.")
            return
        }
        PerfLog.mark("ghostty-terminal-surface-created")
    }

    private func showFailure(_ message: String) {
        let label = NSTextField(wrappingLabelWithString: message)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        failureLabel = label
    }

    func shutdown() {
        guard let surface else { return }
        self.surface = nil
        ghostty_surface_free(surface)
        PerfLog.mark("ghostty-terminal-surface-closed")
    }

    deinit {
        if let surface { ghostty_surface_free(surface) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // No shutdown when leaving the window: hidden tabs and panes being
        // re-split leave it briefly, and TerminalSurfaceStore ends the shell
        // only when its tab closes.
        if window != nil {
            didAttachToWindow = true
            syncScaleAndSize()
            if let surface { ghostty_surface_refresh(surface) }
        }
    }

    /// Splitting moves the view to a new container within the same window,
    /// which doesn't count as a window change, so redraw here too.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard window != nil else { return }
        syncScaleAndSize()
        if let surface { ghostty_surface_refresh(surface) }
    }

    override func layout() {
        super.layout()
        syncScaleAndSize()
    }

    /// Panes resize this view through its container's autoresizing, which does
    /// not always run `layout()`; a stale surface size drew as white blocks.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncScaleAndSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncScaleAndSize()
    }

    private func syncScaleAndSize() {
        guard let surface else { return }
        if let window {
            let scale = window.backingScaleFactor
            ghostty_surface_set_content_scale(surface, scale, scale)
            layer?.contentsScale = scale
        }
        let pixelSize = convertToBacking(bounds.size)
        guard pixelSize.width > 0, pixelSize.height > 0 else { return }
        ghostty_surface_set_size(surface, UInt32(pixelSize.width), UInt32(pixelSize.height))
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, let surface { ghostty_surface_set_focus(surface, true) }
        if accepted { onFocused?() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted, let surface { ghostty_surface_set_focus(surface, false) }
        return accepted
    }

    // MARK: Keyboard and text input

    override func keyDown(with event: NSEvent) {
        guard surface != nil else { super.keyDown(with: event); return }
        pendingKeyEvent = event
        textWasInserted = false
        interpretKeyEvents([event])
        if !textWasInserted { sendKey(event: event, text: nil, action: event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS) }
        pendingKeyEvent = nil
    }

    override func keyUp(with event: NSEvent) {
        sendKey(event: event, text: nil, action: GHOSTTY_ACTION_RELEASE)
    }

    override func flagsChanged(with event: NSEvent) {
        guard let modifier = Self.modifierFlag(for: event.keyCode) else { return }
        let action = event.modifierFlags.contains(modifier) ? GHOSTTY_ACTION_PRESS : GHOSTTY_ACTION_RELEASE
        sendKey(event: event, text: nil, action: action)
    }

    override func doCommand(by selector: Selector) {}

    func insertText(_ value: Any, replacementRange: NSRange) {
        let text: String
        if let attributed = value as? NSAttributedString { text = attributed.string }
        else if let string = value as? String { text = string }
        else { return }

        if hasMarkedText() { unmarkText() }
        guard let surface else { return }
        if let event = pendingKeyEvent {
            textWasInserted = true
            sendKey(event: event, text: text, action: event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS)
        } else {
            text.withCString { ghostty_surface_text(surface, $0, UInt(text.utf8.count)) }
        }
    }

    func setMarkedText(_ value: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if let attributed = value as? NSAttributedString { markedText = NSMutableAttributedString(attributedString: attributed) }
        else if let string = value as? String { markedText = NSMutableAttributedString(string: string) }
        guard let surface else { return }
        let composition = markedText.string
        composition.withCString { ghostty_surface_preedit(surface, $0, UInt(composition.utf8.count)) }
    }

    func unmarkText() {
        guard hasMarkedText() else { return }
        markedText.mutableString.setString("")
        guard let surface else { return }
        ghostty_surface_preedit(surface, "", 0)
    }

    func hasMarkedText() -> Bool { markedText.length > 0 }
    func markedRange() -> NSRange { hasMarkedText() ? NSRange(location: 0, length: markedText.length) : NSRange(location: NSNotFound, length: 0) }
    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(bounds, to: nil))
    }

    private func sendKey(event: NSEvent, text: String?, action: ghostty_input_action_e) {
        guard let surface else { return }
        var key = ghostty_input_key_s()
        key.action = action
        key.mods = Self.ghosttyModifiers(event.modifierFlags)
        key.keycode = UInt32(event.keyCode)
        key.composing = hasMarkedText()
        if let scalar = event.characters(byApplyingModifiers: [])?.unicodeScalars.first {
            key.unshifted_codepoint = scalar.value
        }
        if text != nil {
            let translated = ghostty_surface_key_translation_mods(surface, key.mods)
            let consumed = translated.rawValue & ~(GHOSTTY_MODS_CTRL.rawValue | GHOSTTY_MODS_SUPER.rawValue)
            key.consumed_mods = ghostty_input_mods_e(rawValue: consumed)
        }
        if let text {
            text.withCString { pointer in
                key.text = pointer
                _ = ghostty_surface_key(surface, key)
            }
        } else {
            _ = ghostty_surface_key(surface, key)
        }
    }

    private static func ghosttyModifiers(_ flags: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        var value = GHOSTTY_MODS_NONE.rawValue
        if flags.contains(.shift) { value |= GHOSTTY_MODS_SHIFT.rawValue }
        if flags.contains(.control) { value |= GHOSTTY_MODS_CTRL.rawValue }
        if flags.contains(.option) { value |= GHOSTTY_MODS_ALT.rawValue }
        if flags.contains(.command) { value |= GHOSTTY_MODS_SUPER.rawValue }
        if flags.contains(.capsLock) { value |= GHOSTTY_MODS_CAPS.rawValue }
        return ghostty_input_mods_e(rawValue: value)
    }

    private static func modifierFlag(for keyCode: UInt16) -> NSEvent.ModifierFlags? {
        switch keyCode {
        case 0x38, 0x3C: .shift
        case 0x3B, 0x3E: .control
        case 0x3A, 0x3D: .option
        case 0x37, 0x36: .command
        case 0x39: .capsLock
        default: nil
        }
    }

    // MARK: Clipboard

    func copy(_ sender: Any?) { performBinding("copy_to_clipboard") }
    func paste(_ sender: Any?) { performBinding("paste_from_clipboard") }
    override func selectAll(_ sender: Any?) { performBinding("select_all") }

    private func performBinding(_ binding: String) {
        guard let surface else { return }
        binding.withCString { _ = ghostty_surface_binding_action(surface, $0, UInt(binding.utf8.count)) }
    }

    func completeClipboardRead(state: UnsafeMutableRawPointer?) {
        guard let surface else { return }
        let text = NSPasteboard.general.string(forType: .string)
        var copiedStrings: [UnsafeMutablePointer<CChar>] = []
        defer { copiedStrings.forEach { free($0) } }

        var contents: [ghostty_clipboard_content_s] = []
        if let text, let mime = strdup("text/plain"), let bytes = strdup(text) {
            copiedStrings.append(mime)
            copiedStrings.append(bytes)
            contents.append(ghostty_clipboard_content_s(
                mime: UnsafePointer(mime),
                data: UnsafePointer(bytes),
                len: text.utf8.count
            ))
        }

        guard let availableName = strdup("text/plain") else { return }
        copiedStrings.append(availableName)
        let available: [UnsafePointer<CChar>?] = [UnsafePointer(availableName)]

        contents.withUnsafeBufferPointer { contentBuffer in
            available.withUnsafeBufferPointer { availableBuffer in
                var payload = ghostty_clipboard_complete_s(
                    contents: contentBuffer.baseAddress,
                    contents_len: contentBuffer.count,
                    available: availableBuffer.baseAddress,
                    available_len: availableBuffer.count,
                    confirmed: false,
                    remember: false
                )
                ghostty_surface_complete_clipboard_request(surface, &payload, state)
            }
        }
    }

    // MARK: Pointer and scrolling

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .inVisibleRect, .activeInKeyWindow],
            owner: self
        ))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        sendMouseButton(event, state: GHOSTTY_MOUSE_PRESS, button: GHOSTTY_MOUSE_LEFT)
    }
    override func mouseUp(with event: NSEvent) { sendMouseButton(event, state: GHOSTTY_MOUSE_RELEASE, button: GHOSTTY_MOUSE_LEFT) }
    override func rightMouseDown(with event: NSEvent) { sendMouseButton(event, state: GHOSTTY_MOUSE_PRESS, button: GHOSTTY_MOUSE_RIGHT) }
    override func rightMouseUp(with event: NSEvent) { sendMouseButton(event, state: GHOSTTY_MOUSE_RELEASE, button: GHOSTTY_MOUSE_RIGHT) }
    override func otherMouseDown(with event: NSEvent) { sendMouseButton(event, state: GHOSTTY_MOUSE_PRESS, button: GHOSTTY_MOUSE_MIDDLE) }
    override func otherMouseUp(with event: NSEvent) { sendMouseButton(event, state: GHOSTTY_MOUSE_RELEASE, button: GHOSTTY_MOUSE_MIDDLE) }
    override func mouseMoved(with event: NSEvent) { sendMousePosition(event) }
    override func mouseDragged(with event: NSEvent) { sendMousePosition(event) }
    override func rightMouseDragged(with event: NSEvent) { sendMousePosition(event) }
    override func otherMouseDragged(with event: NSEvent) { sendMousePosition(event) }

    override func scrollWheel(with event: NSEvent) {
        guard let surface else { return }
        let scale = event.hasPreciseScrollingDeltas ? 2.0 : 1.0
        let deltaX = event.scrollingDeltaX * scale
        let deltaY = event.scrollingDeltaY * scale
        let phase = Self.momentumValue(event.momentumPhase)
        let modifiers: Int32 = (event.hasPreciseScrollingDeltas ? 1 : 0) | (phase << 1)
        ghostty_surface_mouse_scroll(surface, deltaX, deltaY, modifiers)
    }

    private func sendMouseButton(_ event: NSEvent, state: ghostty_input_mouse_state_e, button: ghostty_input_mouse_button_e) {
        guard let surface else { return }
        _ = ghostty_surface_mouse_button(surface, state, button, Self.ghosttyModifiers(event.modifierFlags))
    }

    private func sendMousePosition(_ event: NSEvent) {
        guard let surface else { return }
        let point = convert(event.locationInWindow, from: nil)
        ghostty_surface_mouse_pos(surface, point.x, bounds.height - point.y, Self.ghosttyModifiers(event.modifierFlags))
    }

    private static func momentumValue(_ phase: NSEvent.Phase) -> Int32 {
        switch phase {
        case .began: 1
        case .stationary: 2
        case .changed: 3
        case .ended: 4
        case .cancelled: 5
        case .mayBegin: 6
        default: 0
        }
    }
}
#endif
