#if os(macOS)
import AppKit
import Combine
import Foundation

@MainActor
final class WorkspaceModel: ObservableObject {
    enum Destination: String, CaseIterable, Identifiable {
        case terminal
        case browser

        var id: Self { self }
        var title: String { self == .terminal ? "Terminal" : "Browser" }
        var symbol: String { self == .terminal ? "terminal" : "globe" }
    }

    @Published var destination: Destination = .terminal
    @Published private(set) var terminalWorkspaces: [TerminalWorkspace] = []
    @Published private(set) var focusedTerminalWorkspaceID: UUID?
    @Published private(set) var browserTabs: [WorkspaceBrowserTab] = []
    @Published private(set) var focusedBrowserTabID: UUID?
    @Published var isSidebarVisible = true
    @Published var isPalettePresented = false
    @Published var paletteQuery = ""

    let terminalSurfaces = TerminalSurfaceStore()
    /// The terminal area's size, reported by the view; splits that would make
    /// a pane smaller than `TerminalLayout.minimumPaneSize` are refused.
    var terminalCanvasSize: CGSize = .zero
    private var terminalWorkspaceCount = 0
    private var terminalTabCount = 0

    var focusedBrowserTab: WorkspaceBrowserTab? {
        browserTabs.first { $0.id == focusedBrowserTabID }
    }
    var focusedTerminalWorkspace: TerminalWorkspace? {
        terminalWorkspaces.first { $0.id == focusedTerminalWorkspaceID }
    }

    init() {
        terminalSurfaces.onCloseRequested = { [weak self] tabID in self?.closeTerminalTab(tabID) }
        terminalSurfaces.onFocused = { [weak self] tabID in self?.noteTerminalFocused(tabID) }
        newTerminalWorkspace()
        let firstBrowserTab = WorkspaceBrowserTab()
        browserTabs = [firstBrowserTab]
        focusedBrowserTabID = firstBrowserTab.id
        #if DEBUG
        TerminalLayoutCheck.run()
        #endif
    }

    // MARK: Terminal workspaces (sidebar rows)

    /// ⌘N or the sidebar's "New Terminal": a new sidebar row with one pane and one tab.
    func newTerminalWorkspace() {
        terminalWorkspaceCount += 1
        let workspace = TerminalWorkspace(name: "Terminal \(terminalWorkspaceCount)", firstTab: makeTab())
        terminalWorkspaces.append(workspace)
        focusedTerminalWorkspaceID = workspace.id
        destination = .terminal
        PerfLog.mark("terminal-workspace-added count=\(terminalWorkspaces.count)")
    }

    func selectTerminalWorkspace(_ id: UUID) {
        focusedTerminalWorkspaceID = id
        destination = .terminal
    }

    func closeTerminalWorkspace(_ id: UUID) {
        guard let workspace = terminalWorkspaces.first(where: { $0.id == id }) else { return }
        workspace.allTabIDs.forEach(terminalSurfaces.close)
        removeTerminalWorkspace(id)
    }

    // MARK: Tabs and panes (inside the focused workspace)

    /// ⌘T: a new tab in the focused pane.
    func newTerminalTab() {
        guard let index = focusedWorkspaceIndex, var pane = terminalWorkspaces[index].focusedPane else {
            newTerminalWorkspace()
            return
        }
        let tab = makeTab()
        pane.tabs.append(tab)
        pane.selectedTabID = tab.id
        terminalWorkspaces[index].panes[pane.id] = pane
        destination = .terminal
        PerfLog.mark("terminal-tab-added tabs-in-pane=\(pane.tabs.count)")
    }

    /// ⌘D / ⇧⌘D: split the focused pane; the new pane gets one fresh tab and focus.
    func splitFocusedPane(_ direction: TerminalSplitDirection) {
        guard let index = focusedWorkspaceIndex else {
            newTerminalWorkspace()
            return
        }
        var workspace = terminalWorkspaces[index]
        let pending = UUID()
        let proposed = workspace.layout.splitting(workspace.focusedPaneID, direction: direction, adding: pending)
        guard Self.fits(proposed, in: terminalCanvasSize) else {
            NSSound.beep()
            PerfLog.mark("terminal-split-refused too-small")
            return
        }
        let pane = TerminalPane(tab: makeTab())
        workspace.layout = workspace.layout.splitting(workspace.focusedPaneID, direction: direction, adding: pane.id)
        workspace.panes[pane.id] = pane
        workspace.focusedPaneID = pane.id
        terminalWorkspaces[index] = workspace
        destination = .terminal
        PerfLog.mark("terminal-pane-split panes=\(workspace.panes.count)")
    }

    func selectTerminalTab(_ tabID: UUID, in paneID: UUID) {
        guard let index = focusedWorkspaceIndex, var pane = terminalWorkspaces[index].panes[paneID] else { return }
        pane.selectedTabID = tabID
        terminalWorkspaces[index].panes[paneID] = pane
        terminalWorkspaces[index].focusedPaneID = paneID
        destination = .terminal
    }

    func focusTerminalPane(_ paneID: UUID) {
        guard let index = focusedWorkspaceIndex, terminalWorkspaces[index].panes[paneID] != nil,
              terminalWorkspaces[index].focusedPaneID != paneID else { return }
        terminalWorkspaces[index].focusedPaneID = paneID
    }

    /// ⇧⌘] / ⇧⌘[: next or previous tab in the focused pane, wrapping around.
    func cycleTerminalTab(by offset: Int) {
        guard let index = focusedWorkspaceIndex, var pane = terminalWorkspaces[index].focusedPane,
              pane.tabs.count > 1,
              let current = pane.tabs.firstIndex(where: { $0.id == pane.selectedTabID })
        else { return }
        let next = (current + offset + pane.tabs.count) % pane.tabs.count
        pane.selectedTabID = pane.tabs[next].id
        terminalWorkspaces[index].panes[pane.id] = pane
    }

    /// ⌘W in the terminal. Returns false when there was nothing to close.
    @discardableResult
    func closeFocusedTerminalTab() -> Bool {
        guard let tabID = focusedTerminalWorkspace?.focusedPane?.selectedTabID else { return false }
        closeTerminalTab(tabID)
        return true
    }

    /// Closing a tab cascades: an empty pane leaves the split tree, and a
    /// workspace with no panes leaves the sidebar.
    func closeTerminalTab(_ tabID: UUID) {
        guard let index = terminalWorkspaces.firstIndex(where: { $0.paneID(containing: tabID) != nil }),
              let paneID = terminalWorkspaces[index].paneID(containing: tabID),
              var pane = terminalWorkspaces[index].panes[paneID]
        else { return }
        terminalSurfaces.close(tabID)

        let closedIndex = pane.tabs.firstIndex { $0.id == tabID } ?? 0
        pane.tabs.removeAll { $0.id == tabID }
        if !pane.tabs.isEmpty {
            if pane.selectedTabID == tabID {
                pane.selectedTabID = pane.tabs[min(closedIndex, pane.tabs.count - 1)].id
            }
            terminalWorkspaces[index].panes[paneID] = pane
            PerfLog.mark("terminal-tab-closed tabs-in-pane=\(pane.tabs.count)")
            return
        }

        var workspace = terminalWorkspaces[index]
        guard let layout = workspace.layout.removing(paneID) else {
            removeTerminalWorkspace(workspace.id)
            return
        }
        workspace.panes[paneID] = nil
        workspace.layout = layout
        if workspace.focusedPaneID == paneID, let first = layout.paneIDs.first {
            workspace.focusedPaneID = first
        }
        terminalWorkspaces[index] = workspace
        PerfLog.mark("terminal-pane-closed panes=\(workspace.panes.count)")
    }

    func setTerminalSplitRatio(_ ratio: Double, at path: [Bool]) {
        guard let index = focusedWorkspaceIndex else { return }
        terminalWorkspaces[index].layout = terminalWorkspaces[index].layout.settingRatio(ratio, at: path)
    }

    /// Whether every pane of `layout` stays at or above the minimum size in `canvas`.
    /// An unknown (zero) canvas allows the split; the view reports it before any key works.
    private static func fits(_ layout: TerminalLayout, in canvas: CGSize) -> Bool {
        guard canvas.width > 0, canvas.height > 0 else { return true }
        let minimum = TerminalLayout.minimumPaneSize
        return layout.paneFrames(in: CGRect(origin: .zero, size: canvas)).values.allSatisfy {
            $0.width >= minimum.width - 0.5 && $0.height >= minimum.height - 0.5
        }
    }

    private var focusedWorkspaceIndex: Int? {
        terminalWorkspaces.firstIndex { $0.id == focusedTerminalWorkspaceID }
    }

    private func makeTab() -> TerminalTab {
        terminalTabCount += 1
        return TerminalTab(title: "Tab \(terminalTabCount)")
    }

    /// Clicking into a terminal focuses its pane, so ⌘T / ⌘D act where you are.
    private func noteTerminalFocused(_ tabID: UUID) {
        guard let index = focusedWorkspaceIndex,
              let paneID = terminalWorkspaces[index].paneID(containing: tabID),
              terminalWorkspaces[index].focusedPaneID != paneID
        else { return }
        terminalWorkspaces[index].focusedPaneID = paneID
    }

    private func removeTerminalWorkspace(_ id: UUID) {
        let removedIndex = terminalWorkspaces.firstIndex { $0.id == id } ?? 0
        terminalWorkspaces.removeAll { $0.id == id }
        if focusedTerminalWorkspaceID == id {
            focusedTerminalWorkspaceID = terminalWorkspaces.isEmpty
                ? nil
                : terminalWorkspaces[min(removedIndex, terminalWorkspaces.count - 1)].id
        }
        PerfLog.mark("terminal-workspace-closed count=\(terminalWorkspaces.count)")
    }

    // MARK: Browser

    func addBrowserTab(url: URL? = nil) {
        let tab = WorkspaceBrowserTab()
        browserTabs.append(tab)
        focusedBrowserTabID = tab.id
        destination = .browser
        if let url { tab.browser.navigate(to: url) }
        PerfLog.mark("workspace-browser-tab-added count=\(browserTabs.count)")
    }

    func selectBrowserTab(_ tab: WorkspaceBrowserTab) {
        focusedBrowserTabID = tab.id
        destination = .browser
        PerfLog.mark("workspace-browser-tab-selected title=\(tab.title)")
    }

    /// The last tab can close too; the next ⌘W then closes the Workspace window.
    func closeBrowserTab(_ tab: WorkspaceBrowserTab) {
        tab.browser.close()
        let closedIndex = browserTabs.firstIndex { $0.id == tab.id } ?? 0
        browserTabs.removeAll { $0.id == tab.id }
        if focusedBrowserTabID == tab.id {
            focusedBrowserTabID = browserTabs.isEmpty ? nil : browserTabs[min(closedIndex, browserTabs.count - 1)].id
        }
        PerfLog.mark("workspace-browser-tab-closed count=\(browserTabs.count)")
    }

    func togglePalette() {
        isPalettePresented.toggle()
        if !isPalettePresented { paletteQuery = "" }
        PerfLog.mark(isPalettePresented ? "workspace-palette-opened" : "workspace-palette-closed")
    }

    /// Shows the browser side; a URL opens in the focused tab, or a new one if none is open.
    func showBrowser(_ url: URL? = nil) {
        if let url {
            if let tab = focusedBrowserTab {
                tab.browser.navigate(to: url)
            } else {
                addBrowserTab(url: url)
            }
        }
        destination = .browser
    }
}

extension Notification.Name {
    static let adhdOpenBrowserURLRequested = Notification.Name("adhdOpenBrowserURLRequested")
    /// object: "browser" opens the browser side; nil opens the terminal side.
    static let adhdOpenWorkspaceRequested = Notification.Name("adhdOpenWorkspaceRequested")
}
#endif
