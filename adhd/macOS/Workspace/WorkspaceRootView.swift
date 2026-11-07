#if os(macOS)
import AppKit
import SwiftUI
import WebKit

struct WorkspaceRootView: View {
    @ObservedObject var model: WorkspaceModel
    @FocusState private var paletteFocused: Bool
    /// The collapsed sidebar floating over the pane while the pointer is on it.
    @State private var isSidebarPeeking = false

    #if DEBUG
    @ObserveInjection var forceRedraw
    #endif

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))

            HStack(spacing: 10) {
                if model.isSidebarVisible {
                    sidebar
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                // Same top inset in both states: the traffic lights sit over the
                // sidebar when it is visible and are hidden when it is collapsed.
                workspaceContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(10)

            if !model.isSidebarVisible {
                sidebarPeek
            }

            if model.isPalettePresented {
                palette
                    .zIndex(1)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                .allowsHitTesting(false)
        }
        // The full-size AppKit content view still reports the titlebar as a safe
        // area. Ignore it so SwiftUI does not leave a second strip above content.
        .ignoresSafeArea(.all)
        .frame(minWidth: 820, minHeight: 520)
        .animation(.snappy(duration: 0.2), value: model.isSidebarVisible)
        .animation(.snappy(duration: 0.2), value: model.isPalettePresented)
        .animation(.snappy(duration: 0.2), value: isSidebarPeeking)
        .onChange(of: model.isSidebarVisible) { _, _ in isSidebarPeeking = false }
        .onExitCommand {
            if model.isPalettePresented { model.togglePalette() }
        }
        .onChange(of: model.isPalettePresented) { _, presented in
            paletteFocused = presented
        }
        .background {
            WorkspaceTitlebarSidebarToggle(
                isSidebarVisible: model.isSidebarVisible,
                showsWindowControls: model.isSidebarVisible || isSidebarPeeking,
                action: { model.isSidebarVisible.toggle() }
            )
        }
        .enableInjection()
    }

    /// Collapsed sidebar: a thin strip on the leading edge reveals the sidebar
    /// over the pane on hover, and leaving the sidebar hides it again. The
    /// titlebar toggle (shown with it) pins it open.
    private var sidebarPeek: some View {
        ZStack(alignment: .leading) {
            if isSidebarPeeking {
                sidebar
                    .padding(10)
                    .onHover { inside in
                        if !inside { isSidebarPeeking = false }
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            } else {
                Color.clear
                    .frame(width: 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { isSidebarPeeking = true }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Keep the window-control band clear; the native traffic lights
            // and AppKit-hosted sidebar toggle sit above this sidebar content.
            Color.clear.frame(height: 36)

            HStack(spacing: 9) {
                Image(systemName: "sparkle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("adhd")
                    .font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)

            VStack(alignment: .leading, spacing: 5) {
                sidebarSectionTitle("SPACE")
                HStack(spacing: 9) {
                    Image(systemName: "house.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("Personal")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 5) {
                sidebarSectionTitle("TERMINALS")
                // One row per terminal workspace; its splits and tabs live in the pane.
                ForEach(model.terminalWorkspaces) { workspace in
                    WorkspaceSidebarTabRow(
                        title: workspace.name,
                        symbol: workspace.panes.count > 1 ? "rectangle.split.2x1" : "terminal",
                        isSelected: workspace.id == model.focusedTerminalWorkspaceID && model.destination == .terminal,
                        onSelect: { model.selectTerminalWorkspace(workspace.id) },
                        onClose: { model.closeTerminalWorkspace(workspace.id) }
                    )
                }

                sidebarAction("New Terminal", symbol: "plus", action: { model.newTerminalWorkspace() })
            }

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                sidebarSectionTitle("BROWSER")
                ForEach(model.browserTabs) { tab in
                    WorkspaceSidebarTabRow(
                        title: tab.title,
                        symbol: "globe",
                        isSelected: tab.id == model.focusedBrowserTabID && model.destination == .browser,
                        onSelect: { model.selectBrowserTab(tab) },
                        onClose: { model.closeBrowserTab(tab) }
                    )
                }

                sidebarAction("New Tab", symbol: "plus", action: { model.addBrowserTab() })
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
        .frame(width: 224)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background {
            WorkspaceSidebarVisualEffect()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        }
    }

    private func sidebarAction(
        _ title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func sidebarSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.leading, 10)
            .padding(.top, 3)
            .padding(.bottom, 2)
    }

    private var workspaceContent: some View {
        ZStack {
            terminalWorkspace
                .opacity(model.destination == .terminal ? 1 : 0)
                .allowsHitTesting(model.destination == .terminal)
                .accessibilityHidden(model.destination != .terminal)

            if model.browserTabs.isEmpty {
                ContentUnavailableView(
                    "No Browser Tabs",
                    systemImage: "globe",
                    description: Text("Press ⌘T or use New Tab in the sidebar.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(model.destination == .browser ? 1 : 0)
                .allowsHitTesting(model.destination == .browser)
            }

            ForEach(model.browserTabs) { tab in
                browserPane(tab)
                    .opacity(model.destination == .browser && tab.id == model.focusedBrowserTabID ? 1 : 0)
                    .allowsHitTesting(model.destination == .browser && tab.id == model.focusedBrowserTabID)
                    .accessibilityHidden(model.destination != .browser || tab.id != model.focusedBrowserTabID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func browserPane(_ tab: WorkspaceBrowserTab) -> some View {
        VStack(spacing: 0) {
            WorkspaceBrowserToolbar(
                tab: tab,
                browser: tab.browser,
                isSidebarVisible: model.isSidebarVisible,
                onToggleSidebar: { model.isSidebarVisible.toggle() },
                onNewTab: { model.addBrowserTab() }
            )
            Divider()
            WorkspaceBrowserView(model: tab.browser)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(WorkspacePaneSurface(
            background: Color(nsColor: .textBackgroundColor),
            isFocused: model.destination == .browser && model.focusedBrowserTabID == tab.id
        ))
        .padding(8)
    }

    private var terminalWorkspace: some View {
        Group {
            if let workspace = model.focusedTerminalWorkspace {
                terminalLayout(workspace.layout, in: workspace, path: [])
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        model.terminalCanvasSize = size
                    }
                    .padding(8)
            } else {
                ContentUnavailableView(
                    "No Terminals",
                    systemImage: "terminal",
                    description: Text("Press ⌘N or use New Terminal in the sidebar.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The split tree, recursively. `path` addresses each split for divider drags.
    private func terminalLayout(_ layout: TerminalLayout, in workspace: TerminalWorkspace, path: [Bool]) -> AnyView {
        switch layout {
        case .pane(let paneID):
            guard let pane = workspace.panes[paneID] else { return AnyView(EmptyView()) }
            return AnyView(terminalPane(pane, isFocused: workspace.focusedPaneID == paneID))
        case .split(let direction, let ratio, let first, let second):
            return AnyView(TerminalSplitView(
                direction: direction,
                ratio: ratio,
                minimumFirst: first.minimumSize,
                minimumSecond: second.minimumSize,
                onRatioChange: { model.setTerminalSplitRatio($0, at: path) },
                first: terminalLayout(first, in: workspace, path: path + [false]),
                second: terminalLayout(second, in: workspace, path: path + [true])
            ))
        }
    }

    private func terminalPane(_ pane: TerminalPane, isFocused: Bool) -> some View {
        VStack(spacing: 0) {
            terminalTabBar(pane, isFocused: isFocused)
            if let tab = pane.selectedTab {
                TerminalSurfaceView(
                    view: model.terminalSurfaces.view(for: tab.id),
                    isFocused: isFocused && model.destination == .terminal && !model.isPalettePresented
                )
                .id(tab.id)
                .accessibilityLabel("\(tab.title) terminal")
            }
        }
        .modifier(WorkspacePaneSurface(background: .black, isFocused: isFocused))
        // Never let a pane's contents spill over a neighbour, even mid-resize.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipped()
    }

    /// cmux-style: each pane has its own tabs; ⌘T adds one to the focused pane.
    private func terminalTabBar(_ pane: TerminalPane, isFocused: Bool) -> some View {
        HStack(spacing: 6) {
            // The titlebar toggle hides with the sidebar, so the pane offers it.
            if !model.isSidebarVisible {
                Button { model.isSidebarVisible = true } label: {
                    Image(systemName: "sidebar.left")
                }
                .help("Show Sidebar")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(pane.tabs) { tab in
                        TerminalTabChip(
                            title: tab.title,
                            isSelected: tab.id == pane.selectedTabID,
                            isPaneFocused: isFocused,
                            onSelect: { model.selectTerminalTab(tab.id, in: pane.id) },
                            onClose: { model.closeTerminalTab(tab.id) }
                        )
                    }
                }
            }

            Button {
                model.focusTerminalPane(pane.id)
                model.newTerminalTab()
            } label: { Image(systemName: "plus") }
            .help("New Tab (⌘T)")

            Button {
                model.focusTerminalPane(pane.id)
                model.splitFocusedPane(.right)
            } label: { Image(systemName: "rectangle.split.2x1") }
            .help("Split Right (⌘D)")

            Button {
                model.focusTerminalPane(pane.id)
                model.splitFocusedPane(.down)
            } label: { Image(systemName: "rectangle.split.1x2") }
            .help("Split Down (⇧⌘D)")

            Button(action: model.togglePalette) {
                Image(systemName: "magnifyingglass")
            }
            .help("Search Workspace (⌘K)")
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(Color(nsColor: .windowBackgroundColor))
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private var palette: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture { model.togglePalette() }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search terminals or commands", text: $model.paletteQuery)
                        .textFieldStyle(.plain)
                        .focused($paletteFocused)
                        .onSubmit(performFirstPaletteMatch)
                }
                .font(.system(size: 16, weight: .medium))
                .padding(.horizontal, 18)
                .frame(height: 58)

                Divider()
                Text(model.paletteQuery.isEmpty ? "Suggestions" : "Results")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 6)

                paletteRow("New Terminal", detail: "Create a terminal workspace", symbol: "folder.badge.plus") {
                    model.newTerminalWorkspace()
                    model.togglePalette()
                }

                ForEach(filteredTerminalWorkspaces) { workspace in
                    paletteRow(workspace.name, detail: "Terminal  ·  \(workspace.allTabIDs.count) tabs", symbol: "terminal") {
                        model.selectTerminalWorkspace(workspace.id)
                        model.togglePalette()
                    }
                }

                paletteRow("Browser", detail: "Open the WebKit browser", symbol: "globe") {
                    model.destination = .browser
                    model.togglePalette()
                }
            }
            .padding(.bottom, 8)
            .frame(width: 540)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
            .overlay {
                RoundedRectangle(cornerRadius: 17)
                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.24), radius: 28, y: 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func paletteRow(
        _ title: String,
        detail: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .frame(width: 20)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .medium))
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var filteredTerminalWorkspaces: [TerminalWorkspace] {
        let query = model.paletteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.terminalWorkspaces }
        return model.terminalWorkspaces.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func performFirstPaletteMatch() {
        let query = model.paletteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if "new terminal".localizedCaseInsensitiveContains(query) {
            model.newTerminalWorkspace()
            model.togglePalette()
        } else if let workspace = filteredTerminalWorkspaces.first {
            model.selectTerminalWorkspace(workspace.id)
            model.togglePalette()
        } else if "browser".localizedCaseInsensitiveContains(query) {
            model.destination = .browser
            model.togglePalette()
        }
    }
}

/// Two halves of a split with a draggable gap between them.
private struct TerminalSplitView: View {
    let direction: TerminalSplitDirection
    let ratio: Double
    /// Smallest sizes the two subtrees can take; drags stop there.
    let minimumFirst: CGSize
    let minimumSecond: CGSize
    let onRatioChange: (Double) -> Void
    let first: AnyView
    let second: AnyView

    private let gap = TerminalLayout.gap
    @State private var coordinateSpace = UUID()

    var body: some View {
        GeometryReader { geometry in
            let isSideBySide = direction == .right
            let total = max(1, (isSideBySide ? geometry.size.width : geometry.size.height) - gap)
            let firstLength = total * ratio
            let stack = isSideBySide
                ? AnyLayout(HStackLayout(spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))

            stack {
                first
                    .frame(width: isSideBySide ? firstLength : nil, height: isSideBySide ? nil : firstLength)
                    .clipped()
                Color.clear
                    .frame(width: isSideBySide ? gap : nil, height: isSideBySide ? nil : gap)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside {
                            (isSideBySide ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(DragGesture(coordinateSpace: .named(coordinateSpace)).onChanged { value in
                        let position = isSideBySide ? value.location.x : value.location.y
                        let minFirst = isSideBySide ? minimumFirst.width : minimumFirst.height
                        let minSecond = isSideBySide ? minimumSecond.width : minimumSecond.height
                        guard total >= minFirst + minSecond else { return }
                        let clamped = min(total - minSecond, max(minFirst, position - gap / 2))
                        onRatioChange(Double(clamped / total))
                    })
                second
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
            }
            .coordinateSpace(name: coordinateSpace)
        }
    }
}

private struct TerminalTabChip: View {
    let title: String
    let isSelected: Bool
    let isPaneFocused: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.system(size: 10))
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Close \(title)")
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.white.opacity(isPaneFocused ? 0.14 : 0.08) : Color.clear)
        )
        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onTapGesture(perform: onSelect)
    }
}

private struct WorkspaceBrowserView: View {
    @ObservedObject var model: WorkspaceBrowserModel

    #if DEBUG
    @ObserveInjection var forceRedraw
    #endif

    var body: some View {
        ZStack(alignment: .top) {
            WorkspaceWebView(model: model)

            if let navigationError = model.navigationError {
                Label(navigationError, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .animation(.snappy(duration: 0.2), value: model.navigationError)
        .enableInjection()
    }
}

private struct WorkspaceBrowserToolbar: View {
    @ObservedObject var tab: WorkspaceBrowserTab
    @ObservedObject var browser: WorkspaceBrowserModel
    let isSidebarVisible: Bool
    let onToggleSidebar: () -> Void
    let onNewTab: () -> Void

    #if DEBUG
    @ObserveInjection var forceRedraw
    #endif

    var body: some View {
        HStack(spacing: 12) {
            // Only while collapsed; otherwise the titlebar toggle owns this.
            if !isSidebarVisible {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.left")
                }
                .help("Show Sidebar")
            }

            Image(systemName: "globe")
                .foregroundStyle(.secondary)

            Text(tab.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .frame(minWidth: 90, alignment: .leading)

            Button(action: browser.goBack) {
                Image(systemName: "chevron.left")
            }
            .disabled(!browser.canGoBack)
            .help("Back")

            Button(action: browser.goForward) {
                Image(systemName: "chevron.right")
            }
            .disabled(!browser.canGoForward)
            .help("Forward")

            TextField("Search or enter website", text: $browser.addressText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(browser.submitAddress)
                .frame(maxWidth: .infinity)

            Button(action: browser.reload) {
                Image(systemName: "arrow.clockwise")
            }
            .help("Reload")

            Button(action: onNewTab) {
                Image(systemName: "plus")
            }
            .help("New Tab (⌘T)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            if browser.isLoading {
                ProgressView(value: browser.estimatedProgress)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                    .frame(height: 2)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: browser.isLoading)
        .enableInjection()
    }
}

private struct WorkspaceSidebarTabRow: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    #if DEBUG
    @ObserveInjection var forceRedraw
    #endif

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onSelect) {
                HStack(spacing: 9) {
                    Image(systemName: symbol)
                        .frame(width: 18)
                    Text(title)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor.opacity(0.18))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tertiary)
            .help("Close \(title)")
        }
        .contentShape(Rectangle())
        .enableInjection()
    }
}

private struct WorkspacePaneSurface: ViewModifier {
    let background: Color
    let isFocused: Bool

    #if DEBUG
    @ObserveInjection var forceRedraw
    #endif

    func body(content: Content) -> some View {
        content
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.accentColor : Color.white.opacity(0.12),
                        lineWidth: isFocused ? 2 : 1
                    )
                    .allowsHitTesting(false)
            }
        .enableInjection()
    }
}

/// Adds the sidebar toggle to the native titlebar immediately after the
/// traffic lights. AppKit continues to own the window buttons themselves.
private struct WorkspaceTitlebarSidebarToggle: NSViewRepresentable {
    let isSidebarVisible: Bool
    let showsWindowControls: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = WorkspaceWindowChromeAnchorView(frame: .zero)
        DispatchQueue.main.async {
            context.coordinator.attach(to: view.window, content: toggleContent)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(content: toggleContent)
        if !context.coordinator.isAttached {
            DispatchQueue.main.async {
                context.coordinator.attach(to: nsView.window, content: toggleContent)
            }
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    private var toggleContent: WorkspaceTitlebarSidebarToggleContent {
        WorkspaceTitlebarSidebarToggleContent(
            isSidebarVisible: isSidebarVisible,
            showsWindowControls: showsWindowControls,
            action: action
        )
    }

    @MainActor
    final class Coordinator {
        private weak var window: NSWindow?
        private var hostingView: NSHostingView<WorkspaceTitlebarSidebarToggleContent>?
        private var constraints: [NSLayoutConstraint] = []

        var isAttached: Bool { hostingView != nil }

        func attach(to window: NSWindow?, content: WorkspaceTitlebarSidebarToggleContent) {
            guard let window, self.window !== window,
                  let closeButton = window.standardWindowButton(.closeButton),
                  let miniButton = window.standardWindowButton(.miniaturizeButton),
                  let zoomButton = window.standardWindowButton(.zoomButton),
                  let titlebarView = zoomButton.superview
            else { return }

            detach()
            self.window = window

            let host = NSHostingView(rootView: content)
            host.translatesAutoresizingMaskIntoConstraints = false
            titlebarView.addSubview(host)

            let buttonGap = miniButton.frame.minX - closeButton.frame.maxX
            let installedConstraints = [
                host.leadingAnchor.constraint(equalTo: zoomButton.trailingAnchor, constant: buttonGap),
                host.centerYAnchor.constraint(equalTo: zoomButton.centerYAnchor),
                host.widthAnchor.constraint(equalToConstant: 28),
                host.heightAnchor.constraint(equalToConstant: 24)
            ]
            NSLayoutConstraint.activate(installedConstraints)
            constraints = installedConstraints
            hostingView = host
            applyVisibility(content.showsWindowControls)
        }

        func update(content: WorkspaceTitlebarSidebarToggleContent) {
            hostingView?.rootView = content
            applyVisibility(content.showsWindowControls)
        }

        /// The window controls belong to the sidebar: hidden (and so not
        /// clickable over the pane) while it is collapsed. Full screen keeps
        /// them, since the system's reveal strip needs the green button.
        private func applyVisibility(_ showsWindowControls: Bool) {
            guard let window else { return }
            let hidden = !showsWindowControls && !window.styleMask.contains(.fullScreen)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(type)?.isHidden = hidden
            }
            hostingView?.isHidden = hidden
        }

        func detach() {
            NSLayoutConstraint.deactivate(constraints)
            constraints.removeAll()
            hostingView?.removeFromSuperview()
            hostingView = nil
            window = nil
        }
    }
}

/// The representable spans the root background, so it must never intercept
/// clicks intended for the workspace beneath it.
private final class WorkspaceWindowChromeAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct WorkspaceTitlebarSidebarToggleContent: View {
    let isSidebarVisible: Bool
    let showsWindowControls: Bool
    let action: () -> Void

    #if DEBUG
    @ObserveInjection var forceRedraw
    #endif

    var body: some View {
        Button(action: action) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isSidebarVisible ? "Hide Sidebar" : "Show Sidebar")
        .enableInjection()
    }
}

/// Frosted fill for the inset sidebar surface.
private struct WorkspaceSidebarVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .withinWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = .popover
        view.blendingMode = .withinWindow
        view.state = .active
    }
}

private struct WorkspaceWebView: NSViewRepresentable {
    let model: WorkspaceBrowserModel

    func makeNSView(context: Context) -> WKWebView {
        model.makeWebView()
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.model?.detach(nsView)
    }

    @MainActor
    final class Coordinator {
        weak var model: WorkspaceBrowserModel?

        init(model: WorkspaceBrowserModel) {
            self.model = model
        }
    }
}
#endif
