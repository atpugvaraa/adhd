# Claude project guide

This is Aarav's private macOS and iOS app, named **adhd**. Read [`docs/PRODUCT_VISION.md`](docs/PRODUCT_VISION.md) before proposing or changing product behavior. It is the current handoff for user intent, decisions, current prototype status, references, and known regressions. The older [`README.md`](README.md) is useful history, but parts of its roadmap and source layout predate the current prototypes.

## Working rules

- Preserve the user's current working tree. It contains intentional staged, unstaged, and untracked work. Inspect `git status` and diffs before changing files; never reset, clean, or replace unrelated work.
- The user has explicitly paused broad Workspace-shell redesign after visual regressions. Do not make another speculative geometry/sidebar pass. First compare both sidebar states with the screenshots and requirements in `docs/PRODUCT_VISION.md`, then make a small change and inspect the running app in both states.
- Use the Ora Browser and Nook Browser as primary references for the shared browser/workspace shell and sidebar; use Enso for terminal and GhosttyKit integration patterns; use TinyCast for universal search; use boring.notch for notch module ideas. Learn from their working patterns and APIs. If source code is reused, retain required license notices and meet the source license obligations even though this app is private.
- Keep macOS lifecycle/window ownership in AppKit, with SwiftUI for notch and workspace content where appropriate. Keep the iOS lifecycle SwiftUI-owned. Share domain logic and data contracts where useful; do not force shared UI.
- Preserve the existing project-local Ghostty setup. Follow `README.md` and `scripts/link-ghostty.sh`; do not restore an external framework link or delete ignored local dependency artifacts.
- Follow `PERFORMANCE_LOGGING_GUIDE.md`: log lifecycle, meaningful transitions, expensive work, and failures; avoid render/tick/body-loop logging. Do not claim a build, launch, or visual check passed unless it was actually performed.
- Do not execute terminal commands, send messages, change system settings, or let an agent act on the user's behalf without a clear user action.
- The user sometimes wants a fast implementation based on references and sometimes wants to learn by doing. Follow the current request; do not turn a requested implementation into an unsolicited tutorial or ask them to re-approve already stated preferences.

## Graphify

The Graphify skill is installed in the user's Claude environment. For codebase architecture questions, first consult `graphify-out/graph.json` and `graphify-out/GRAPH_REPORT.md` when present, then follow the installed Graphify skill's query workflow. After meaningful code changes, refresh the project graph using Graphify's update workflow. The graph is a navigation aid; source code and `docs/PRODUCT_VISION.md` remain authoritative.
