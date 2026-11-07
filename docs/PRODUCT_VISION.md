# adhd — product and implementation handoff

This document captures Aarav's stated goals and decisions so another coding assistant can continue without redesigning the product from scratch. The product is personal software for Aarav, and its scope is intentionally broad. The implementation should still proceed in small, reviewable slices. Do not treat every future idea as a current feature request.

## Product in one paragraph

`adhd` is a personal Apple-platform system that lowers the friction of capturing a thought, returning to useful work, and handling everyday tasks. On Mac it combines a Dynamic Island-like notch surface with a long-lived workspace for a terminal and an internal browser. The notch should present useful modules such as active music, quick search, and a file shelf only when relevant. Search should route the user's intent to an app, System Setting, web page, thought capture, terminal, or future module. An iPhone companion should share important data and logic while using an interface suited to iOS. Later, the app can help resurface thoughts, break work into small starts, support focus, and connect approved work and social sources.

## User's motivation and desired feel

- Aarav gets short bursts of motivation to study, learn, or build something. Enthusiasm often drops when the next coding step is unclear or feels too large. The app should reduce the activation energy by keeping ideas reachable and making the first small action clear.
- Notes in scattered files and saved browser tabs tend to disappear from attention. Capturing something is not enough; the system should make it easy to find and resurface at a useful time.
- This should be a daily-use tool with concrete utility, not a generic “what's next” dashboard. Music, search, file handling, browser, and terminal should save real friction.
- Aarav accepts maintenance cost in exchange for a personal system that fits his workflow and wants to learn from mature open-source applications. Implement bounded slices so the large vision stays understandable.
- Some parts are learning exercises (AppKit, UIKit, SwiftUI); others should move quickly by adapting proven patterns. Follow the current ask instead of assuming every feature must be built from first principles.

## Platform and lifecycle decisions

- The app name is **adhd**; do not rename it or question it.
- macOS application lifecycle, status item, windows, panels, and native terminal host belong to AppKit. SwiftUI owns the notch's feature content and can compose Workspace content. UIKit is for deliberate iOS-native work or a concrete platform need.
- iOS uses its own SwiftUI app lifecycle. Plan the domain models, persistence contracts, and synchronization for both platforms from the start; the Mac and iPhone surfaces may differ substantially. Reuse logic/data where useful, not UI for its own sake.
- The Dock icon should stay hidden while the app only provides its notch/menu-bar utility. A long-lived Workspace window should cause a Dock icon to appear. When the last Workspace window closes, the Dock icon should disappear again while the notch/menu-bar app remains available.
- The notch is a top-edge panel associated with the physical MacBook notch, not a conventional app window.

## macOS notch surface

### Interaction and surface

- A compact, notch-shaped black surface sits under/blends with the physical camera notch. Hover expands it; leaving collapses it. Keep the animation stable: no repeated hover enter/exit oscillation, flicker, or expansion restarting mid-flight.
- AppKit owns the panel and lifecycle; SwiftUI owns the surface shape/content, interaction state, and module composition. The panel frame and SwiftUI layout must agree so content does not overflow or leave an oversized invisible/hit-test region.
- Liquid Glass was explored and explicitly removed for now. Keep the ordinary dark surface until requested again.
- Avoid manual feature-switch buttons in the bottom row. The universal search field is the primary interaction and should infer the relevant route/module from the query.
- File Shelf should appear when a file is dragged onto the notch, not occupy the ordinary home surface. Music should appear only when music is actively playing.
- On hover, focus the search field. The global `⌘Space` shortcut should open/focus it; the shortcut should dismiss/collapse it when appropriate. Focus and hover must not fight each other.
- Use layout debug backgrounds/geometry only when diagnosing real layout issues, then keep temporary visualization commented/removed as the project convention requires. Prefer explicit ownership of sizing, padding, clipping, and hit testing over guessing.

### Universal search

The search bar is meant to behave like a compact Raycast/TinyCast-style command surface, not a decorative text field.

Current intended result policy:

1. Up to two matching applications.
2. Up to two matching System Settings destinations.
3. One web search or direct website result. In the future, a recognized terminal intent may replace the generic web row with a terminal action.

That is a maximum of five normal results. Search should use fuzzy matching (the user specifically requested Jaro–Winkler) and learn from application searches, selections, and launches so frequently used apps rank more usefully. Hide irrelevant built-in apps rather than returning every app installed on the Mac. TinyCast is the primary behavioral reference for app/settings search.

Keyboard and actions:

- Up/down arrows move the selected row; Return performs it. Selection must be visible and should scroll into view.
- Launch selected apps, open System Settings panes, and route websites/searches into `adhd`'s own browser instead of Dia.
- Typing `term` or `terminal` opens the Workspace.
- A thought is saved only when the user's text is enclosed in quotation marks, for example `"remember to ask about X"`. Save the exact quoted text; then clear the query and return the notch to its ordinary collapsed state.
- After any successful selected action, reset the search and collapse the notch. Errors should be visible and should not silently discard text.
- Future search actions include clipboard history, launching/running an explicitly submitted terminal command, settings search, workspace tabs, and module commands. Never execute an inferred command automatically; require an explicit user selection/submission.

### Music module

- Use the active system music item only while playback is active. Current implementation has a compact “dynamic island” state and an expanded now-playing card.
- Compact state expands the notch width to roughly 310 points. Artwork stays at the left; the right side shows **remaining time = total duration − current playback time**. Keep a `Spacer` between the artwork and remaining time; do not group-center them.
- Do not show the track name in compact mode. Expanded mode can show artwork, title, artist, progress, remaining time, and transport controls.
- Artwork should transition between compact and expanded states with `matchedGeometryEffect`. Content must move with the parent geometry rather than fade as a detached overlay. Keep horizontal inset consistent with the bottom inset; the user was satisfied with the doubled horizontal spacing after iterative visual tuning, so do not casually retune it.
- Preserve the existing working player behavior; it was explicitly called “working perfectly” and committed historically, though the current repo has later uncommitted work. Inspect current state before changing it.

### File Shelf, AirDrop, conversion

- Reveal the shelf only on file drag-over/drop at the notch. Stage file references and show staged items; allow opening or removing an entry. Removing an entry must not delete or mutate the original file.
- This shelf is a base for easier AirDrop/share workflows and file conversion. Those are desired modules, not necessarily implemented. Later conversion should be explicit about source, output format, destination, and completion; never overwrite source by surprise.
- Current code has `FileShelfStore`, `FileShelfItem`, `ShelfDropService`, and a SwiftUI shelf view. It persists the local list in Application Support.

## Long-lived Workspace: terminal and browser

### Shared shell and sidebar

- Terminal and browser live in the same Workspace window. They use one common app shell, one common collapsible/floating sidebar, and the same visual wrapper/background. The right-hand pane content is what differs between terminal and browser.
- Sidebar content should manage spaces/work areas and the lists of terminal sessions and browser tabs. Browser tabs and terminal sessions are distinct item types, but they belong to this shared navigation shell; the app should not show three fake/pre-opened terminal sessions.
- The sidebar should be collapsible and feel inset/floating within the same app shell. The user referenced Ora Browser and Nook Browser for sidebar, browser tab model, and shell; Enso for terminal multiplexer/session management. Study their actual layout and interaction patterns before changing this area.
- Traffic lights and sidebar control belong in the intended sidebar/window chrome. The native title bar should not show an extra title or leave a dead blank strip. Do not create overlapping duplicate traffic lights or place them over the terminal content.
- The terminal/browser content pane should use the shared wrapper as specified by reference. The user previously clarified that the terminal focus outline is desired; it is not an accidental “card” defect. Preserve intentional focus treatment and avoid adding a second black surround.
- Shortcuts: `⌘T` creates a terminal session/tab when terminal context is active and a browser tab when browser context is active. `⌘W` closes the active terminal session/browser tab and must not close the whole Workspace window while a tab can be closed.
- The user previously showed a reference with a search overlay for tabs, commands, and processes. Workspace search/palette can grow to find tabs, terminal commands/processes, and sessions; that is a future piece unless specifically in scope.

### Browser

- Use WebKit (`WKWebView`) as the browser engine. The user considered Chromium/Crest and chose WebKit because they prefer to maintain it for personal use.
- Dia is unreliable for the user's workflow; URLs selected from universal search should open in the internal browser.
- Ora Browser and Nook Browser are primary references for WebKit setup, browser tabs, sidebar, navigation bar, and resource/lifecycle management. Learn their proven patterns and keep `WKWebView` state isolated per tab with clear lifetime/cleanup. Do not treat the browser as an unrelated black view.
- Browser tabs should show useful titles/domains, support new/close/select, URL entry, back/forward/reload, and preserve normal web content. The current browser is a prototype; verify behavior in the app before calling it complete.

### Terminal / Ghostty

- GhosttyKit is the terminal engine; Enso is the reference for the local GhosttyKit build and terminal multiplexer/UI patterns. Learn Enso's architecture rather than copying its app source wholesale.
- Keep Ghostty source under `references/ghostty`, build the xcframework locally, and keep the project-root `GhosttyKit.xcframework` symlink ignored. See README and `scripts/link-ghostty.sh`. The project-local dependency was an explicit user requirement; do not replace it with another app's absolute path or remove it.
- Separate the process-wide Ghostty runtime from each terminal surface/session. Each session owns its Ghostty surface and releases it exactly once. Do not send an initial command on session creation.
- Desired direction includes terminal tabs/sessions and a proper multiplexer, plus split panes. Current code includes a runtime, terminal view, and workspace session model, but the old October 25 design/spec says the first slice was only one terminal and is now stale about tabs/browser being deferred. Prefer current user requirements and source state over that old spec.
- `⌘T` / `⌘W` behavior follows active terminal context as above. Workspace hiding/minimizing should work with normal macOS shortcuts, including `⌘M`.

## Thought support and focus — later product layer

This is a core reason for the app, but the user explicitly deferred building the thought-resurfacing module until the basic useful notch/workspace modules exist. Keep it in product context without displacing current module work.

- Quick capture is available from anywhere on Mac, especially `⌘Space`; a quoted sentence saves the thought and returns immediately to current work.
- Keep the original thought intact. It should later resurface in planned windows when Aarav often has discretionary time (including time currently lost to reels) and possibly at a likely-free moment, such as a class unexpectedly ending. An unused Mac plus a narrow iPhone app-use pattern may be a clue, but must never be treated as certainty.
- Notifications are gentle nudges, not urgent alarms. Ignore/dismiss should quietly retry during another planned window or a later likely-free period.
- When opened, show the thought as written and one suggested first action beneath it. An LLM may draft a tiny step; user can edit/decline it. The goal is to teach task breakdown and make starting easier, not take over the work.
- Add optional Pomodoro/focus chunks and real distraction blocking later. For offline tasks, investigate Apple Screen Time / Family Controls on iPhone; for online work, consider only privacy-conscious and permissioned activity signals. Research current platform policy, entitlements, runtime limits, consent, and explainability before promising device control or monitoring. User must remain in charge and be able to correct inferred availability.
- Cross-device sync should let Mac capture and iPhone resurface (and vice versa) with clear offline/conflict behavior. Data, privacy, local-first behavior, and sync backend have not been decided.

## Work/social context integrations — future

Aarav wants important updates from sources such as X/Twitter, WhatsApp, Discord, and work to be easier to stay current on without creating dozens of reminders. Explore APIs, permissions, platform policy, and local-LLM/agent feasibility first. Summaries and suggested actions can help; do not send replies, alter messages, or autonomously act on external services without the user's explicit action.

## Current repository snapshot and caution

Repository: `/Users/aaravgupta/Programming/Swift/AppKit/adhd`.

Current architecture visible in source:

- `adhd/adhdApp.swift`: conditional iOS SwiftUI and macOS entry points.
- `adhd/macOS/AppDelegate.swift`: AppKit application lifecycle, notch/status-item setup, hotkey, workspace launch and Dock/menu-bar coordination.
- `adhd/macOS/Notch/`: SwiftUI notch composition and shape, search, search model, music, file shelf, and layout diagnostics.
- `adhd/macOS/Workspace/`: window factory/controller boundary, shared workspace model/root, browser model, Ghostty runtime and native terminal host.
- `adhd/shared/`: planned/shared thought, resource, persistence, sync, focus, notification, use-case, and performance-logging types. Many files remain comment scaffolds; do not assume all are implemented.
- `adhd/iOS/`: SwiftUI starter, quick-capture surface, UIKit learning example, Screen Time research scaffold, and workspace handoff placeholder. iOS is not yet a functional synchronized companion.
- `PERFORMANCE_LOGGING_GUIDE.md`: project logging rules.

## Reference repositories

These are deliberate architecture and interaction references. Before implementing a related feature, inspect the relevant current source, platform APIs, lifecycle, and dependency approach rather than relying on a superficial screenshot or an old recollection.

- [Enso](https://github.com/amanfromsolan/enso): GhosttyKit integration, terminal sessions/multiplexer, and terminal workspace interaction patterns.
- [Ora Browser](https://github.com/the-ora/browser): browser/workspace shell, collapsible/floating sidebar, tab model, window chrome, and WebKit integration.
- [Nook Browser](https://github.com/nook-browser/nook): WebKit lifecycle, browser tabs, sidebar, and browser resource management; compare its approach with Ora.
- [boring.notch](https://github.com/TheBoredTeam/boring.notch): notch/Dynamic Island surface and useful module interaction patterns.
- [TinyCast](https://github.com/abue-ammar/tinycast): universal search behavior, app and settings search, ranking, and keyboard navigation.
- [Crest](https://github.com/pauljoda/Crest): was considered as a Chromium option; the current user decision is to keep WebKit for maintainability.
- [the-ora/browser](https://github.com/the-ora/browser): original browser reference supplied by the user; use the Ora Browser repository above as the same primary browser-shell reference.

Use reference projects as evidence for proven strategies, and adapt those strategies to this app's requirements. If source code is copied, preserve its license and required notices and comply with its terms; private/personal use does not erase those obligations.

Important current Workspace regression: user stopped work on October 27 because the latest sidebar/window-shell changes regressed the app. In the expanded-sidebar screenshot the Workspace pane begins far too high/left, collides with the traffic lights/titlebar, and appears detached from the intended inset shell. In the collapsed-sidebar screenshot, the pane remains offset from the correct top content area and the shell does not look like the intended Ora/Nook reference. The two screenshots in the conversation are the acceptance reference for the current broken state; do not claim this has been fixed. The user asked to stop and plan before continuing.

Update 2026-11-07 (chrome slice 1, uncommitted): empty unified `NSToolbar` for titlebar metrics, `NSHostingView.safeAreaRegions = []`, native traffic lights and titlebar toggle hidden while the sidebar is collapsed, one top inset for both states, pane-level Show Sidebar button only while collapsed. Checked in the running app for terminal and browser in both states; captures in `docs/screenshots/workspace-chrome-2026-11-07/`. Not yet checked: full screen, window dragging from the top band, Aarav's own visual sign-off. Slice 2 (same day, uncommitted): while collapsed, hovering an 8pt strip on the leading edge floats the sidebar over the pane with the traffic lights; leaving it hides it; the titlebar toggle pins it. Checked over terminal and browser, including selecting a row from the floating sidebar. See `docs/WORKSPACE_REFERENCE_STUDY.md`.

The user has repeatedly rejected speculative padding changes and visual changes validated only by static reasoning. They authorized live UI inspection for this app. When workspace layout work resumes, first inventory the exact current frames/layout modifiers and compare both expanded and collapsed states in the running app. Make one bounded correction, then capture both states. Preserve the working terminal runtime, browser, and notch features while adjusting shell chrome.

The worktree contains intentional staged/unstaged/untracked work. Do not clean/reset/revert it. The earlier user request to revert a particular old regression was completed against the GitHub base, after which new work continued; current files may have later uncommitted modifications.

## Implementation priorities and sequencing

The overall goal is large; use small functional slices. The user has not authorized a new coding slice in this handoff task. A sensible sequence for the next work session is:

1. Inspect and document the current workspace geometry against expanded and collapsed sidebar states. Agree on one shared shell and pane contract before touching layout.
2. Restore a clean shared app shell/sidebar and traffic-light ownership while preserving existing tab/session state.
3. Verify browser tabs, URL routing from search, and browser control/lifecycle.
4. Verify terminal tabs/session lifecycle and context-sensitive `⌘T`/`⌘W`; then evolve split/multiplexer UI using Enso patterns.
5. Polish the notch modules/search only with concrete user feedback, preserving already-working music and capture actions.
6. After daily-use Mac modules are dependable, return to thought resurfacing, cross-device data/sync, focus, Screen Time, and integrations.

Do not bundle a shell redesign, browser engine rewrite, and terminal multiplexer rewrite into one change. Preserve source truth and label proposals, prototypes, and verified behavior separately.
