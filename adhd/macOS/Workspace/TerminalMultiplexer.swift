#if os(macOS)
import CoreGraphics
import Foundation

/// Terminal multiplexing, cmux style: a sidebar row is a `TerminalWorkspace`; it
/// holds a binary split tree of panes (Enso's `SplitNode` shape), and every pane
/// holds its own tabs. ⌘T adds a tab to the focused pane, ⌘D / ⇧⌘D split it.
/// Value types only; live Ghostty views live in `TerminalSurfaceStore`.

enum TerminalSplitDirection: Equatable {
    /// Side by side (⌘D).
    case right
    /// Stacked (⇧⌘D).
    case down
}

struct TerminalTab: Identifiable, Equatable {
    let id = UUID()
    let title: String
}

struct TerminalPane: Identifiable, Equatable {
    let id = UUID()
    var tabs: [TerminalTab]
    var selectedTabID: UUID

    init(tab: TerminalTab) {
        tabs = [tab]
        selectedTabID = tab.id
    }

    var selectedTab: TerminalTab? { tabs.first { $0.id == selectedTabID } }
}

indirect enum TerminalLayout: Equatable {
    case pane(UUID)
    /// `ratio` is the first child's share: left for `.right`, top for `.down`.
    case split(TerminalSplitDirection, ratio: Double, first: TerminalLayout, second: TerminalLayout)

    static let minimumRatio = 0.15

    /// Pane ids in reading order (left to right, top to bottom).
    var paneIDs: [UUID] {
        switch self {
        case .pane(let id): [id]
        case .split(_, _, let first, let second): first.paneIDs + second.paneIDs
        }
    }

    /// Smallest usable pane: room for the tab bar and a few lines/columns of text.
    static let minimumPaneSize = CGSize(width: 260, height: 150)
    /// Space between split halves (also the divider's drag area).
    static let gap: CGFloat = 8

    /// Each pane's rectangle when the tree fills `rect`, matching TerminalSplitView.
    func paneFrames(in rect: CGRect) -> [UUID: CGRect] {
        switch self {
        case .pane(let id):
            return [id: rect]
        case .split(let direction, let ratio, let first, let second):
            let gap = Self.gap
            let firstRect: CGRect, secondRect: CGRect
            if direction == .right {
                let firstWidth = (rect.width - gap) * ratio
                firstRect = CGRect(x: rect.minX, y: rect.minY, width: firstWidth, height: rect.height)
                secondRect = CGRect(x: rect.minX + firstWidth + gap, y: rect.minY,
                                    width: rect.width - firstWidth - gap, height: rect.height)
            } else {
                let firstHeight = (rect.height - gap) * ratio
                firstRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstHeight)
                secondRect = CGRect(x: rect.minX, y: rect.minY + firstHeight + gap,
                                    width: rect.width, height: rect.height - firstHeight - gap)
            }
            return first.paneFrames(in: firstRect).merging(second.paneFrames(in: secondRect)) { a, _ in a }
        }
    }

    /// The smallest size this subtree can take without any pane going under the minimum.
    var minimumSize: CGSize {
        switch self {
        case .pane:
            return Self.minimumPaneSize
        case .split(let direction, _, let first, let second):
            let a = first.minimumSize, b = second.minimumSize
            return direction == .right
                ? CGSize(width: a.width + Self.gap + b.width, height: max(a.height, b.height))
                : CGSize(width: max(a.width, b.width), height: a.height + Self.gap + b.height)
        }
    }

    /// Splits `target`, putting `newPane` after it (right of / below).
    func splitting(_ target: UUID, direction: TerminalSplitDirection, adding newPane: UUID) -> TerminalLayout {
        switch self {
        case .pane(let id) where id == target:
            .split(direction, ratio: 0.5, first: self, second: .pane(newPane))
        case .pane:
            self
        case .split(let d, let ratio, let first, let second):
            .split(d, ratio: ratio,
                   first: first.splitting(target, direction: direction, adding: newPane),
                   second: second.splitting(target, direction: direction, adding: newPane))
        }
    }

    /// Removes a pane; its sibling takes the parent split's whole space.
    /// nil when the removed pane was the only one.
    func removing(_ target: UUID) -> TerminalLayout? {
        switch self {
        case .pane(let id):
            return id == target ? nil : self
        case .split(let d, let ratio, let first, let second):
            switch (first.removing(target), second.removing(target)) {
            case (nil, let remaining?), (let remaining?, nil): return remaining
            case (let f?, let s?): return .split(d, ratio: ratio, first: f, second: s)
            case (nil, nil): return nil
            }
        }
    }

    /// Sets the ratio of the split reached by `path` (false = first child, true = second).
    func settingRatio(_ newRatio: Double, at path: [Bool]) -> TerminalLayout {
        guard case .split(let d, let ratio, let first, let second) = self else { return self }
        guard let step = path.first else {
            let clamped = min(1 - Self.minimumRatio, max(Self.minimumRatio, newRatio))
            return .split(d, ratio: clamped, first: first, second: second)
        }
        let rest = Array(path.dropFirst())
        return step
            ? .split(d, ratio: ratio, first: first, second: second.settingRatio(newRatio, at: rest))
            : .split(d, ratio: ratio, first: first.settingRatio(newRatio, at: rest), second: second)
    }
}

struct TerminalWorkspace: Identifiable, Equatable {
    let id = UUID()
    let name: String
    var panes: [UUID: TerminalPane]
    var layout: TerminalLayout
    var focusedPaneID: UUID

    init(name: String, firstTab: TerminalTab) {
        let pane = TerminalPane(tab: firstTab)
        self.name = name
        panes = [pane.id: pane]
        layout = .pane(pane.id)
        focusedPaneID = pane.id
    }

    var focusedPane: TerminalPane? { panes[focusedPaneID] }
    var allTabIDs: [UUID] { layout.paneIDs.flatMap { panes[$0]?.tabs.map(\.id) ?? [] } }

    /// The pane holding a tab, if this workspace has it.
    func paneID(containing tabID: UUID) -> UUID? {
        panes.first { $0.value.tabs.contains { $0.id == tabID } }?.key
    }
}

#if DEBUG
/// Minimal self-check of the split tree; run from a debugger or a test target.
enum TerminalLayoutCheck {
    static func run() {
        let a = UUID(), b = UUID(), c = UUID()
        var layout = TerminalLayout.pane(a)
        layout = layout.splitting(a, direction: .right, adding: b)
        layout = layout.splitting(b, direction: .down, adding: c)
        assert(layout.paneIDs == [a, b, c])
        assert(layout.removing(b)?.paneIDs == [a, c])
        assert(layout.removing(a)?.paneIDs == [b, c])
        assert(TerminalLayout.pane(a).removing(a) == nil)
        let frames = layout.paneFrames(in: CGRect(x: 0, y: 0, width: 808, height: 408))
        assert(frames[a]?.width == 400 && frames[b]?.height == 200 && frames[c]?.minY == 208)
        assert(layout.minimumSize.width == TerminalLayout.minimumPaneSize.width * 2 + TerminalLayout.gap)
        if case .split(_, let ratio, _, _) = layout.settingRatio(0.01, at: []) {
            assert(ratio == TerminalLayout.minimumRatio)
        } else { assertionFailure("expected a split") }
    }
}
#endif
#endif
