import SwiftUI
import HotSwiftUI

struct NotchSearchBar: View {
    @Binding private var query: String
    @FocusState.Binding private var isFocused: Bool
    let onSubmit: () -> Void
    let onMoveSelection: (Int) -> Void
    /// A digit was typed; return true to consume it (trigger chips 1–7).
    let onDigit: (Int) -> Bool
    /// Esc was pressed; return true to consume it.
    let onEscape: () -> Bool
    @ObserveInjection private var redraw

    init(
        query: Binding<String>,
        isFocused: FocusState<Bool>.Binding,
        onSubmit: @escaping () -> Void,
        onMoveSelection: @escaping (Int) -> Void,
        onDigit: @escaping (Int) -> Bool = { _ in false },
        onEscape: @escaping () -> Bool = { false }
    ) {
        self._query = query
        self._isFocused = isFocused
        self.onSubmit = onSubmit
        self.onMoveSelection = onMoveSelection
        self.onDigit = onDigit
        self.onEscape = onEscape
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.58))

            TextField("Search or capture a thought", text: $query)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .foregroundStyle(.white)
                .font(.system(size: 14))
                .onSubmit(onSubmit)
                .onKeyPress(keys: [.downArrow], phases: [.down, .repeat]) { press in
                    guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                        return .ignored
                    }
                    onMoveSelection(1)
                    return .handled
                }
                .onKeyPress(keys: [.upArrow], phases: [.down, .repeat]) { press in
                    guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                        return .ignored
                    }
                    onMoveSelection(-1)
                    return .handled
                }
                .onKeyPress(characters: .decimalDigits, phases: .down) { press in
                    guard press.modifiers.intersection([.command, .control, .option]).isEmpty,
                          let digit = Int(press.characters), onDigit(digit)
                    else { return .ignored }
                    return .handled
                }
                .onKeyPress(.escape) {
                    onEscape() ? .handled : .ignored
                }

            if !query.isEmpty {
                Button {
                    query = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: NotchLayoutMetrics.searchBarHeight)
        .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        .enableInjection()
    }
}
