# Workspace reference study (2026-11-07)

Goal from Aarav: the Workspace should actually organize work, not be a feature demo. Browser tabs and terminal sessions live side by side, can be mixed inside folders, and are grouped into spaces.

This note records what the reference apps actually do (from source, shallow clones taken 2026-11-07) and proposes an adhd model plus bounded slices. Nothing here is implemented yet.

Scope of reading: targeted files only (models, sidebar, window chrome, splits), not full repositories.

| Repo | Commit | License |
|---|---|---|
| the-ora/browser | 4e6cfd1 (2026-09-17) | GPL-3.0 |
| nook-browser/nook | 1804812 (2026-11-06) | GPL-3.0 |
| amanfromsolan/enso | a54e909 (2026-09-02) | GPL-3.0 |
| pauljoda/Crest | 71d883d (2026-11-06) | MPL-2.0 |
| manaflow-ai/cmux | be5e2433 (2026-11-06) | GPL-3.0-or-later (server dirs BUSL-1.1) |

## What each reference does

### Ora — spaces, tab sections, hibernation
- `ora/Features/Tabs/Models/TabContainer.swift`: a **container = space** (name, emoji, tabs, folders, history). SwiftData `@Model`.
- `Tab.swift`: `TabType` is `pinned | fav | normal`; ordering is an `Int order`. Live objects (`browserPage`, delegates, loading state) are `@Transient` — persisted record and live WebKit object are separate.
- `Folder.swift` exists but tabs have no folder relationship; folders are barely wired up.
- `TabManager.cleanupOldTabs()`: destroys the web view of normal, inactive, non-media tabs past a timeout (hibernation); the row stays.
- `Core/BrowserEngine/BrowserEngineProfile.swift`: each space gets its own `WKWebsiteDataStore(forIdentifier:)` (separate logins per space).
- Window chrome: plain titled window, transparent titlebar. Native traffic lights are **hidden** outside full screen (`WindowAccessor.swift`) and Ora draws its own image-based `WindowControls` inside the sidebar header. Collapsed sidebar = hover the left edge to show a `FloatingSidebarOverlay`.

### Nook — the best tree model
- `Packages/NookTabsCore` is a pure Swift package (no UI) holding the whole tab tree. Key types in `Model.swift`:
  - `SpaceRecord`: id, name, icon, accent, order, optional shared `dataStoreID`.
  - `Parent`: `.favorites(space) | .pinned(space) | .tabs(space) | .folder(itemID)`.
  - `Item`: id, `parent`, `order`, `kind` (`.tab(url, title) | .folder`), `customTitle`.
  - One **flat list of items with parent pointers**, not nested arrays. Moving an item = changing `parent` + `order`.
- `OrderKey.swift`: base-62 fractional keys so inserting between two siblings writes one item (built for sync).
- `TabTree` validates moves: cycles, max depth, no folders in favorites, etc.
- Window chrome (`App/NookApp.swift`, `App/Window/WindowView.swift`): `.fullSizeContentView`, transparent titlebar, and an **empty unified `NSToolbar`** "to put the traffic lights where Apple's own apps have them". Native lights are kept; `TrafficLightsView` is the only code that shows/hides them and fades them with the sidebar.

### Enso — terminal spaces, folders, splits, chrome
- `Models/TerminalSession.swift`: `SidebarSpace` has `pinnedItems: [SidebarPinnedItem]` (`.tab | .folder`, folders nest) plus `ephemeralSessions` and `lastSelection`.
- `TerminalSession`: title with `TitleOrigin` (`shell < auto < user`, higher never overwritten), working directory, branch, status, `isSleeping` (shell torn down, row and cwd kept).
- `Models/SplitTree.swift`: `indirect enum SplitNode { leaf(sessionID), split(direction, ratio, first, second) }`. Every leaf is a real session; `SplitContainer` groups a tree. Ratios are clamped.
- `Views/TerminalRootView.swift` chrome: empty unified toolbar for titlebar metrics; sidebar toggle hosted in the titlebar pinned to the zoom button; lights faded **and disabled** when the sidebar chrome is hidden ("invisible buttons must not swallow clicks"), always kept in full screen.

### Crest — native lights moved onto the sidebar
- `CrestMac/.../NativeWindowControls/BrowserNativeWindowControlsHostView.swift`: keeps the real AppKit buttons (native actions and accessibility) and repositions them so they sit on the sidebar; toolbar exists only for titlebar metrics outside full screen. Most elaborate of the four; good reference if the lights ever need to follow the sidebar to the right side.

### cmux — mixing terminal and browser
- `Sources/Panels/Panel.swift`: one `PanelType` enum (`terminal`, `browser`, `markdown`, …). A workspace's split panes host panels of any type, so terminal and browser sit in one split.
- Scale warning: `Sources/Workspace.swift` is ~15.8k lines. Take the idea (one item-kind enum, splits don't care about kind), not the structure.

## Findings that apply to adhd right now

1. **Collapsed-sidebar collision.** All three native-light apps (Nook, Enso, Crest) hide or move the lights with the sidebar. adhd leaves them visible over the content in the collapsed state, then pads content down 44pt to dodge them. That padding difference (24 vs 44) is why the pane jumps between states.
2. **No toolbar for metrics.** Nook and Enso both install an empty unified `NSToolbar` so AppKit places the lights at the standard inset. adhd has none, so its hard-coded bands don't match the real titlebar.
3. **License note.** `WorkspaceTitlebarSidebarToggle.Coordinator.attach` in `WorkspaceRootView.swift` closely matches Enso's `installToggle` (same constraint to the zoom button using the close/mini gap). Enso is GPL-3.0. Decide: rewrite it independently, or keep it with Enso's notice and accept GPL terms for adhd if it is ever distributed.
4. **Model is two parallel lists.** `WorkspaceModel` holds `terminalSessions` and `browserTabs` separately plus a `destination` switch, so mixing and folders can't be expressed.

## Proposed adhd model (own code, ideas from Nook + Enso + cmux)

```swift
struct WorkspaceSpace: Identifiable, Codable {
    let id: UUID
    var name: String
    var icon: String          // SF Symbol or emoji
    var lastSelectedItemID: UUID?
}

enum WorkspaceParent: Hashable, Codable {
    case pinned(spaceID: UUID)
    case tabs(spaceID: UUID)
    case folder(itemID: UUID)
}

enum WorkspaceItemKind: Hashable, Codable {
    case folder(isOpen: Bool)
    case browser(url: URL?, title: String)
    case terminal(workingDirectory: String, title: String)
}

struct WorkspaceItem: Identifiable, Codable {
    let id: UUID
    var parent: WorkspaceParent
    var kind: WorkspaceItemKind
    var customTitle: String?
}
// Ordering: array position among siblings. ponytail: switch to fractional keys (Nook's OrderKey idea) only when sync lands.
```

- One flat `[WorkspaceItem]`; folders hold browser and terminal items together.
- Persisted records never own live objects. A separate runtime registry maps item id → `WKWebView` / Ghostty surface, created on first select, torn down on close or sleep (Ora's hibernation, Enso's sleeping tab).
- Splits later: Enso-style `SplitNode` whose leaves are item ids of **either** kind (cmux idea).
- Per-space website data store later: `WKWebsiteDataStore(forIdentifier:)` (macOS 14+), as Ora and Nook do.
- `⌘T` creates an item of the focused item's kind in the active space's tabs section; `⌘W` closes the focused item.

## Status (2026-11-07)

Slices 1–2 are done (uncommitted). Terminal multiplexing is in, the cmux way (2026-11-07, uncommitted): sidebar row = terminal workspace (⌘N); Enso-shaped split tree of panes (⌘D / ⇧⌘D, draggable dividers); each pane has its own tabs (⌘T, ⇧⌘] / ⇧⌘[); ⌘W cascades tab → pane → workspace → window. Ghostty views live in `TerminalSurfaceStore`, so shells survive splits, tab switches and sidebar switches, and `exit` closes only its tab. Files: `TerminalMultiplexer.swift`, `TerminalWorkspaceView.swift`, `WorkspaceModel.swift`. Slices 3–7 are **deferred by Aarav**: polish the existing notch/browser/terminal for daily use first, since adhd is meant to replace Dia and his current setup; revisit spaces/folders only once the basics are dependable.

## Proposed slices (each separately approved, each verified in the running app)

1. **Chrome contract.** Empty unified toolbar; native lights + titlebar toggle hidden and disabled when the sidebar is collapsed, shown when visible; one top inset for both states (delete the 24/44 split). Files: `MainWindowFactory.swift`, `WorkspaceRootView.swift`. Capture both states before and after.
2. **Hover-reveal sidebar** when collapsed (Ora/Nook/Enso pattern), lights shown with it.
3. **Tree model** as above in a pure Swift file plus one assert-based check; `WorkspaceModel` adapts to it with no visual change.
4. **Sidebar renders the tree:** space switcher, Pinned + Tabs sections, folders with disclosure, mixed rows, rename, move-to-folder via context menu. Drag reorder after.
5. **Runtime registry + sleeping** for web views and terminal surfaces.
6. **Persistence** as JSON in Application Support (same approach as `FileShelfStore`).
7. **Mixed splits**, then **per-space data stores**.
