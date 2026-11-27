import SwiftUI
import HotSwiftUI

/// Shown right after a quoted thought saves: one optional tap or keystroke
/// (1–7) to note what set it off. Esc or collapsing the notch skips.
struct NotchTriggerChips: View {
    let onPick: (ThoughtTrigger) -> Void
    @ObserveInjection private var redraw

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Thought saved. What set it off? 1–7, or Esc to skip", systemImage: "checkmark.circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))

            // Must fit 388pt in one row; badges keep their size so they never vanish.
            HStack(spacing: 3) {
                ForEach(Array(ThoughtTrigger.allCases.enumerated()), id: \.element) { index, trigger in
                    Button { onPick(trigger) } label: {
                        HStack(spacing: 3) {
                            Text("\(index + 1)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.45))
                                .fixedSize()
                            Text(trigger.label)
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .padding(.horizontal, 5)
                        .frame(height: 24)
                        .background(.white.opacity(0.09), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(trigger.phrase)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .enableInjection()
    }
}

/// The Thoughts route: recent thoughts, newest first, with time and trigger,
/// plus the most common trigger of the past week when there is one.
struct NotchThoughtsView: View {
    @State private var thoughts: [Thought] = []
    @ObserveInjection private var redraw

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if thoughts.isEmpty {
                Text("No thoughts yet. Type \"something in quotes\" to save one.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
            } else {
                if let top = ThoughtTrigger.mostCommon(in: thoughts, since: Date().addingTimeInterval(-7 * 86_400)) {
                    Text("Most common trigger this week: \(top.phrase)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(thoughts) { thought in
                            row(thought)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: NotchLayoutMetrics.searchResultsViewportHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { load() }
        .enableInjection()
    }

    private func row(_ thought: Thought) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(thought.text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
            Text(detail(for: thought))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }

    private func detail(for thought: Thought) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        let time = formatter.localizedString(for: thought.createdAt, relativeTo: Date())
        guard let trigger = thought.trigger else { return time }
        return "\(time) · \(trigger.phrase)"
    }

    private func load() {
        do {
            thoughts = try CaptureThought().recent().sorted { $0.createdAt > $1.createdAt }
        } catch {
            PerfLog.error("Could not load thoughts: \(error.localizedDescription)")
        }
    }
}
