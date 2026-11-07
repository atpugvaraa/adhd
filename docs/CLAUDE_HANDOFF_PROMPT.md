# Copy-ready Claude handoff prompt

```text
You are continuing Aarav Gupta's private Apple-platform application, `adhd`, at:
/Users/aaravgupta/Programming/Swift/AppKit/adhd

Start by reading the repository's CLAUDE.md and docs/PRODUCT_VISION.md. Then inspect git status and the relevant current source before making any changes. The worktree intentionally contains staged, unstaged, and untracked work; preserve it. Do not reset, clean, or replace unrelated changes.

The product brief is authoritative for Aarav's intent and decisions. The current app is a prototype, not a completed product. Distinguish what exists in source from future ideas. The user has paused workspace-shell redesign because recent layout changes regressed both expanded and collapsed sidebar states. Do not make speculative padding/layout edits. First inspect the current hierarchy and frames, compare both states to the screenshots and requirements recorded in docs/PRODUCT_VISION.md, and propose a bounded correction before implementation. Preserve existing working behavior.

Use these proven applications as concrete references. Inspect their relevant current code and integration strategies before implementing related work:
- Enso (Ghostty terminal / multiplexer): https://github.com/amanfromsolan/enso
- Ora Browser (shared workspace shell, sidebar, browser tabs, WebKit): https://github.com/the-ora/browser
- Nook Browser (WebKit, tabs, sidebar, lifecycle): https://github.com/nook-browser/nook
- boring.notch (notch module and interaction patterns): https://github.com/TheBoredTeam/boring.notch
- TinyCast (universal search, app/settings results, ranking, keyboard navigation): https://github.com/abue-ammar/tinycast
- Crest was considered, but Aarav's current decision is WebKit rather than Chromium: https://github.com/pauljoda/Crest

Learn from these projects' real architecture and proven integration approaches. Do not claim to have inspected a repository unless you actually did. Reuse source only when necessary; retain required copyright/license notices and comply with each source license even though `adhd` is private.

Core product direction:
- Mac lifecycle/windows/panels are AppKit-owned; notch feature content is SwiftUI. iOS owns a separate SwiftUI lifecycle. Share domain logic/data contracts and synchronization where useful, not necessarily UI.
- Notch: stable hover expansion and global Cmd+Space focus; search field is the primary control. Liquid Glass is deferred. File Shelf appears only during file drag/drop. Music appears only while playing.
- Universal search: up to 2 apps + 2 System Settings + 1 web/direct-site result; fuzzy Jaro-Winkler matching plus usage weighting; arrow-key selection and Return action. Quoted input such as "remember this" saves an exact thought. `term` opens Workspace. Successful actions reset/collapse the notch. URLs route to the internal browser. Never execute inferred commands without explicit selection/submission.
- Music: compact width around 310 points; artwork left and remaining duration (total minus current) right with a Spacer; no song name in compact mode; preserve matched-geometry artwork transition and the side/bottom inset balance the user accepted.
- File Shelf stages file references without mutating/deleting originals; future work includes easier AirDrop/share and explicit file conversion.
- Workspace: terminal and browser share one collapsible/floating sidebar and shell/wrapper. Only the right pane differs by type. Browser uses WebKit and its own tabs; terminal uses locally built GhosttyKit and sessions/multiplexer. Cmd+T creates the tab/session matching the active pane; Cmd+W closes that tab/session, not the whole Workspace. Dock icon appears while a long-lived Workspace window exists and disappears when its last window closes; the menu-bar/notch app remains available.
- Later: cross-device thought resurfacing, planned free-time nudges and carefully qualified availability inference, original thought plus optional LLM-generated first step, Pomodoro/focus and researched Screen Time controls, and permissioned work/social update summaries. These are plans, not current behavior. User remains in control; no autonomous messages, settings changes, or command execution.

Follow PERFORMANCE_LOGGING_GUIDE.md. Verify claims with the appropriate artifact; for UI changes, inspect the running app in both sidebar states. Do not bundle unrelated shell, browser, and terminal rewrites into one change.

Graphify is installed in the Claude environment. Follow the installed Graphify skill. The generated code graph is in graphify-out/ and is a navigation aid, not the source of truth; docs/PRODUCT_VISION.md and the source code are authoritative. The initial Graphify extraction reports duplicate Swift import/module nodes, so account for that limitation when querying it.

Current request from Aarav: use this context to continue carefully. Do not start a new implementation until the user identifies or approves the next bounded slice.
```
