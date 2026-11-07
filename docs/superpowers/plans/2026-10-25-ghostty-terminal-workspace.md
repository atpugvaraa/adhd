# Ghostty Terminal Workspace Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show one interactive Ghostty-backed shell in the existing macOS Workspace window.

**Architecture:** `AppDelegate` continues to own the app/window lifecycle. `WorkspaceViewController` hosts a SwiftUI workspace root; a native AppKit terminal view owns one Ghostty surface. A process-wide runtime owns Ghostty initialization/configuration and services wakeups. The browser, tabs, and splits remain later slices.

**Tech Stack:** Swift 6.3 / Xcode 27.1, AppKit, SwiftUI, GhosttyKit.xcframework (libghostty), existing `PerfLog`.

**Spec:** `docs/superpowers/specs/2026-10-25-ghostty-terminal-workspace-design.md`

## Global Constraints

- Keep the macOS application and window lifecycle AppKit-owned.
- Do not change the iOS target.
- Start one shell in the user's home directory and do not send an initial command.
- Do not copy Enso or Ghostty application source code.
- Do not modify the separate `swiftty` or Ghostty checkouts.
- Do not commit the 260 MB GhosttyKit binary; use a local checkout/link documented for this personal project.
- Keep `PerfLog` at lifecycle, meaningful timing, and failure boundaries; never log render/tick loops.
- Defer browser, tabs, splits, persistence, and command automation.

## Review Focus

- **Framework missing or incompatible:** the macOS build must fail at dependency resolution/linking with a clear setup message; Task 1 checks framework slices and build resolution.
- **Ghostty initialization failure:** the app must log the failure and show a useful terminal-unavailable state rather than crash; Task 2's smoke check covers this path where it can be induced.
- **Surface creation failure:** no invalid surface should be retained; Task 3 checks the error path and release behavior.
- **Window resize or detach:** the surface must receive nonzero bounds and resize without spawning another shell; Task 3 verifies repeated resize and reopen.
- **Input and clipboard:** ordinary typing, modifier keys, and standard copy/paste must reach the shell; Task 3 performs a manual interaction check.

---

### Task 1: Link the local GhosttyKit build

**Files:**
- Create: `scripts/link-ghostty.sh`
- Modify: `.gitignore`
- Modify: `adhd.xcodeproj/project.pbxproj`
- Modify: `README.md`
- Build resources from: `references/ghostty/zig-out/share/ghostty` and `references/ghostty/zig-out/share/terminfo`

**Interfaces:**
- Produces the local framework path `Frameworks/GhosttyKit.xcframework` as a symlink to the selected Ghostty checkout's `macos/GhosttyKit.xcframework`.
- The script accepts one argument: the path to an existing Ghostty checkout. It validates the macOS arm64 slice and does not build or mutate the checkout.

- [ ] **Step 1: Add the link script** that validates the supplied checkout and creates ignored local symlinks for `references/ghostty` and `Frameworks/GhosttyKit.xcframework` without replacing existing real directories. Require the built Ghostty resource and terminfo directories too.
- [ ] **Step 2: Add Xcode references** for `Frameworks/GhosttyKit.xcframework` and the two resource directories. Link the static library in the macOS Frameworks phase without embedding it; copy `ghostty` and `terminfo` folders into the app's Resources directory.
- [ ] **Step 3: Document local setup** in `README.md`, including the Enso-style Ghostty source build command for a machine without the existing artifact.
- [ ] **Step 4: Run the link script** against the existing checkout at `/Users/aaravgupta/Programming/Swift/SwiftUI/swiftty/references/ghostty`; verify all local links resolve and the separate checkout's Git status is unchanged.
- [ ] **Step 5: Build the macOS target** with `/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -project adhd.xcodeproj -scheme adhd -destination 'platform=macOS' build` and confirm `import GhosttyKit` resolves and resources are present in the app bundle.

### Task 2: Add the process-wide Ghostty runtime

**Files:**
- Create: `adhd/macOS/Workspace/GhosttyRuntime.swift`

**Interfaces:**
- `@MainActor final class GhosttyRuntime`
- `static let shared: GhosttyRuntime`
- `func ensureStarted() -> Bool`
- `func shutdown()`

- [ ] **Step 1: Implement one-time Ghostty initialization** and config loading; set bundled resource paths before `ghostty_init` when available.
- [ ] **Step 2: Register the wakeup callback** so Ghostty requests are coalesced onto the main actor and call `ghostty_app_tick` there.
- [ ] **Step 3: Add runtime lifecycle logs** using `PerfLog` for initialization duration, successful startup, shutdown, and failures only.
- [ ] **Step 4: Build the macOS target** and confirm callbacks and C API imports compile under the project's concurrency settings.

### Task 3: Host one terminal surface in the Workspace window

**Files:**
- Create: `adhd/macOS/Workspace/GhosttyTerminalView.swift`
- Create: `adhd/macOS/Workspace/TerminalWorkspaceView.swift`
- Modify: `adhd/macOS/Workspace/WorkspaceViewController.swift`

**Interfaces:**
- `@MainActor final class GhosttyTerminalView: NSView, NSTextInputClient` owns one optional `ghostty_surface_t` and accepts a working-directory string.
- `struct TerminalWorkspaceView: View` embeds the AppKit terminal surface through `NSViewRepresentable`.
- `WorkspaceViewController` hosts `TerminalWorkspaceView` without changing Workspace window ownership or Dock policy.

- [ ] **Step 1: Implement surface creation and ownership**: ensure the runtime is started, create one surface with the home directory and the native view as platform/user data, and free it exactly once on teardown.
- [ ] **Step 2: Forward native view lifecycle and sizing**: focus, backing scale, nonzero bounds, resize, and window attachment/detachment to the existing surface.
- [ ] **Step 3: Forward text input and standard clipboard callbacks** needed for ordinary shell use; do not add terminal tabs, splits, command injection, or agent hooks.
- [ ] **Step 4: Replace the placeholder Workspace label** with an `NSHostingView` for `TerminalWorkspaceView`, preserving the existing AppKit window controller and activation-policy transitions.
- [ ] **Step 5: Add focused `PerfLog` marks/errors** for surface creation, close, and failure; avoid per-keystroke and per-render logging.
- [ ] **Step 6: Build and manually smoke-check**: open Workspace, type `pwd` and `echo terminal-ready`, resize, copy/paste text, close and reopen Workspace, and confirm only one shell is created per open window.

## Self-Review

- Spec coverage: the three tasks cover dependency linking, runtime ownership, one terminal surface, logging, and the manual success check. Browser and multiplexer features are explicitly deferred.
- Interface consistency: `TerminalWorkspaceView` creates the native view; the native view calls `GhosttyRuntime.shared.ensureStarted()` before creating its surface; workspace teardown releases the surface while the app runtime stays alive.
- No automated tests are added in this first native rendering slice; verification is an Xcode macOS build plus the explicit manual smoke check above.
- Execution approach: implement natively in this session to keep the tightly coupled C API/runtime/view work in one context and move quickly.
