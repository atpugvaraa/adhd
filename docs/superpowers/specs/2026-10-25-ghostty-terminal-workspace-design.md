# Ghostty Terminal in the Workspace — Design

**Status:** Draft for review

## Intent

Make the existing macOS Workspace window a useful long-lived workspace by showing one real, interactive terminal powered by GhosttyKit. Keep the app's AppKit-owned lifecycle and Dock behavior. The browser will become another workspace surface in a later slice.

## Goals

- Opening **Open Workspace** shows a shell in the existing Workspace window.
- The terminal accepts normal keyboard input, renders shell output, and resizes with the window.
- The shell uses the user's default shell and Ghostty configuration where available, starting in the home directory.
- The terminal can use standard copy and paste.
- Closing the Workspace window releases its terminal surface and restores the menu-bar-only activation policy already implemented by `AppDelegate`.
- Keep Ghostty's process/runtime lifecycle separate from the view that owns one terminal surface.
- Add focused `PerfLog` events around runtime initialization, surface creation/teardown, and failures; avoid logging render/tick loops.

## Architecture

`AppDelegate` continues to own the `NSApplication` lifecycle and the Workspace window. `WorkspaceViewController` continues to own the window content boundary and hosts a SwiftUI workspace root. The SwiftUI view embeds one AppKit terminal surface view.

A process-wide `GhosttyRuntime` initializes libghostty once, owns the Ghostty app/configuration, registers callbacks, and services Ghostty wakeups on the main thread. A `GhosttyTerminalView` owns one `ghostty_surface_t`, forwards native keyboard/clipboard/focus/resize events, and frees the surface when its workspace view is torn down. The Ghostty app runtime remains alive until app termination.

This follows Enso's separation of runtime, per-session surface ownership, and native view responsibilities as an architectural reference. No Enso or Ghostty application source code will be copied into `adhd`.

## Dependency and resources

A locally built `GhosttyKit.xcframework` already exists on this Mac at `/Users/aaravgupta/Programming/Swift/SwiftUI/swiftty/macos/GhosttyKit.xcframework`; it is a symlink into that project's Ghostty checkout and contains a macOS arm64/x86_64 static library. The first local integration may reference this existing artifact through a project-local symlink following Enso's `Frameworks -> references/ghostty` pattern. Do not modify the `swiftty` checkout or its Git state. Record the expected local dependency path and setup/rebuild command so the project can later be made portable without committing the 260 MB framework binary.

Bundle the Ghostty runtime resources needed for a normal shell (including shell integration and terminfo) from the Ghostty checkout. Do not depend on another installed terminal application's private bundle resources.

## Scope boundaries

Included: one terminal surface, runtime initialization, native input/output, resize/focus, standard clipboard, teardown, Xcode framework linking, required Ghostty resources, and focused logging.

Deferred: browser/WebKit, search-to-browser routing, terminal tabs, split panes/multiplexing, session persistence, process icons, custom terminal settings UI, AI or automatic command execution, and iOS changes.

## Success check

Build the macOS target. Open the Workspace window and confirm the prompt appears, typing a harmless command and receiving output works, resizing preserves rendering, copy/paste works, and closing the window ends the shell while leaving the menu-bar app available. Confirm the iOS target's source and behavior are unchanged.

## Calls made for this first slice

- Start the first shell in the user's home directory; do not run a command automatically.
- Use Ghostty's user-level config defaults; no custom terminal theme settings yet.
- Keep the existing Dock/menu-bar transition logic and Workspace window size unless a terminal minimum size is required for usability.
- The current local framework artifact is for fast local iteration only; a reproducible bootstrap/pinning policy remains a follow-up decision.
