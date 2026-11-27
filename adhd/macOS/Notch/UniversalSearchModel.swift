import AppKit
import Combine
import Foundation

struct UniversalSearchResult: Identifiable {
    enum Action {
        case launch(URL)
        case open(URL)
        case saveThought(String)
        /// `browser` opens the Workspace on its browser side instead of the terminal.
        case openWorkspace(browser: Bool)
        /// Calculator result: Return copies it.
        case copyText(String)
        /// Clipboard history: Return puts the entry back on the clipboard.
        case restoreClipboard(UUID)
        /// Informational row (e.g. rates still loading); Return does nothing.
        case none
    }

    let title: String
    let detail: String
    let symbol: String
    let action: Action

    var id: String { "\(title)|\(detail)" }
}

/// Owns search matching and actions; the SwiftUI field only edits a query and renders results.
@MainActor
final class UniversalSearchModel: ObservableObject {
    @Published private(set) var results: [UniversalSearchResult] = []
    @Published private(set) var statusMessage: String?
    @Published private(set) var selectedIndex = 0
    @Published private(set) var completedActionCount = 0
    /// A just-saved thought offered an optional trigger tag (chips in the notch).
    @Published private(set) var thoughtAwaitingTrigger: Thought?

    private let captureThought = CaptureThought()
    private var applications: [SearchCatalog.Application] = []
    private var settingsPanes: [SearchCatalog.SettingsPane] = []
    private var isRefreshingCatalog = false
    private var lastQuery = ""
    private var ratesObservation: AnyCancellable?
    private let usageStore = ApplicationUsageStore.shared

    init() {
        refreshCatalog()
        // Currency rows wait for rates; show the result as soon as they land.
        ratesObservation = CurrencyRates.shared.$rates.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !lastQuery.isEmpty else { return }
                update(query: lastQuery)
            }
        }
    }

    /// Rescans apps and Settings panes off the main actor so new installs show up.
    /// Called on launch and whenever the notch opens.
    func refreshCatalog() {
        guard !isRefreshingCatalog else { return }
        isRefreshingCatalog = true
        Task {
            let timer = PerfLog.start("universal-search-catalog-scan")
            let (apps, panes) = await Task.detached(priority: .userInitiated) {
                (SearchCatalog.scanApplications(), SearchCatalog.scanSettingsPanes())
            }.value
            PerfLog.end(timer)
            if apps.count != applications.count || panes.count != settingsPanes.count {
                PerfLog.info("Search catalog: \(apps.count) apps, \(panes.count) settings panes")
            }
            applications = apps
            settingsPanes = panes
            isRefreshingCatalog = false
        }
    }

    func update(query: String) {
        lastQuery = query
        statusMessage = nil
        // Typing something new means the trigger question was skipped.
        if thoughtAwaitingTrigger != nil, !query.isEmpty { skipTrigger(collapse: false) }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            setResults([])
            return
        }

        if let thought = Self.quotedThought(in: query) {
            setResults([UniversalSearchResult(
                title: "Save thought",
                detail: "Keep this wording for later",
                symbol: "quote.bubble",
                action: .saveThought(thought)
            )])
            return
        }

        let lowered = query.lowercased()
        if let filter = Self.clipboardFilter(in: lowered) {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            let matches = ClipboardHistoryStore.shared.search(filter).prefix(100)
            setResults(matches.map { entry in
                UniversalSearchResult(
                    title: entry.title,
                    detail: "\(entry.kind.rawValue.capitalized) · \(formatter.localizedString(for: entry.date, relativeTo: Date()))",
                    symbol: entry.symbol,
                    action: .restoreClipboard(entry.id)
                )
            })
            return
        }
        if Self.shelfKeywords.contains(lowered) || Self.thoughtsKeywords.contains(lowered) {
            // The notch shows the File Shelf itself for these; nothing to pick.
            setResults([])
            return
        }
        if Self.terminalWorkspaceKeywords.contains(lowered) {
            setResults([UniversalSearchResult(
                title: "Open Workspace",
                detail: "Terminal",
                symbol: "terminal",
                action: .openWorkspace(browser: false)
            )])
            return
        }
        // Browser names lead with the Workspace browser; for "safari" the usual
        // results (the Safari app included) follow below it.
        let browserWorkspaceRow: [UniversalSearchResult] = Self.browserWorkspaceKeywords.contains(lowered)
            ? [UniversalSearchResult(
                title: "Open Workspace",
                detail: "Browser",
                symbol: "globe",
                action: .openWorkspace(browser: true)
            )]
            : []

        // A unit or currency conversion leads with its result; Return copies it.
        let conversionRow: [UniversalSearchResult]
        switch Converter.convert(query) {
        case .value(let text, let detail):
            conversionRow = [UniversalSearchResult(
                title: "= \(text)", detail: detail, symbol: "arrow.left.arrow.right",
                action: .copyText(text)
            )]
        case .waitingForRates:
            conversionRow = [UniversalSearchResult(
                title: "Getting exchange rates…", detail: "Currency · ECB reference rates",
                symbol: "arrow.left.arrow.right", action: .none
            )]
        case nil:
            conversionRow = []
        }

        // An expression leads with its result; Return copies it.
        // With k/m/b/t suffixes ("10m + 5.6m + 500k") the answer comes back the
        // same way ("16.1m"), with the full number underneath.
        let calculatorRow: [UniversalSearchResult] = Calculator.evaluateDetailed(query).map { result in
            let full = Calculator.format(result.value)
            let shown = result.usedSuffix ? Calculator.compact(result.value) : full
            return [UniversalSearchResult(
                title: "= \(shown)",
                detail: result.usedSuffix
                    ? "\(result.value.formatted(.number.precision(.fractionLength(0...2)))) · Return copies \(shown)"
                    : "Calculator · Return copies the result",
                symbol: "equal.circle",
                action: .copyText(shown)
            )]
        } ?? []

        let searchTerms = Self.searchTerms(from: query)
        let timer = PerfLog.start("universal-search-match")
        defer { PerfLog.end(timer) }

        let appResults = applications
            .compactMap { app -> RankedResult? in
                guard let matchScore = Self.score(searchTerms, against: app.name) else { return nil }
                let usageScore = usageStore.rankingBoost(for: app.usageKey)
                return RankedResult(
                    result: UniversalSearchResult(
                        title: app.name,
                        detail: "Application",
                        symbol: "app",
                        action: .launch(app.url)
                    ),
                    score: matchScore + usageScore
                )
            }
            .sorted {
                $0.score == $1.score
                    ? $0.result.title.localizedCaseInsensitiveCompare($1.result.title) == .orderedAscending
                    : $0.score > $1.score
            }

        let settingsResults = settingsPanes
            .compactMap { setting -> RankedResult? in
                let score = ([setting.title] + setting.aliases)
                    .compactMap { Self.score(searchTerms, against: $0) }
                    .max()
                guard let score else { return nil }
                return RankedResult(
                    result: UniversalSearchResult(
                        title: setting.title,
                        detail: "System Settings",
                        symbol: "gearshape",
                        action: .open(setting.url)
                    ),
                    score: score
                )
            }
            .sorted {
                $0.score == $1.score
                    ? $0.result.title.localizedCaseInsensitiveCompare($1.result.title) == .orderedAscending
                    : $0.score > $1.score
            }

        var webResults: [UniversalSearchResult] = []
        if let url = Self.webURL(from: query) {
            webResults.append(UniversalSearchResult(
                title: "Open \(url.host() ?? query)",
                detail: "Website",
                symbol: "globe",
                action: .open(url)
            ))
        } else {
            webResults.append(UniversalSearchResult(
                title: "Search the web for ‘\(query)’",
                detail: "Web Search",
                symbol: "magnifyingglass",
                action: .open(Self.webSearchURL(for: query))
            ))
        }

        let visibleResults = conversionRow
            + calculatorRow
            + browserWorkspaceRow
            + appResults.prefix(2).map(\.result)
            + settingsResults.prefix(2).map(\.result)
            + Array(webResults.prefix(1))
        setResults(visibleResults)
    }

    func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + offset, 0), results.count - 1)
    }

    func submit(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard results.indices.contains(selectedIndex) else { return }
        perform(results[selectedIndex])
    }

    func perform(_ result: UniversalSearchResult) {
        switch result.action {
        case .launch(let url):
            let application = applications.first { $0.url == url }
            if let application {
                usageStore.recordSearch(for: application.usageKey)
            }

            let timer = PerfLog.start("universal-search-launch")
            let opened = NSWorkspace.shared.open(url)
            PerfLog.end(timer)
            if opened, let application {
                usageStore.recordOpen(for: application.usageKey)
            } else if !opened {
                PerfLog.warning("Could not open selected application")
            }
            if opened { completeAction() }
        case .open(let url):
            let timer = PerfLog.start("universal-search-open-url")
            let isWebURL = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            let opened: Bool
            if isWebURL {
                NotificationCenter.default.post(name: .adhdOpenBrowserURLRequested, object: url)
                opened = true
            } else {
                opened = NSWorkspace.shared.open(url)
            }
            PerfLog.end(timer)
            if opened {
                completeAction()
            } else {
                PerfLog.warning("Could not open selected URL")
            }
        case .saveThought(let text):
            do {
                // Stay open for one optional keystroke: what set it off?
                thoughtAwaitingTrigger = try captureThought(text)
                setResults([])
                PerfLog.mark("quick-thought-saved")
            } catch {
                statusMessage = "Couldn’t save thought"
                PerfLog.error("Quick thought save failed: \(error.localizedDescription)")
            }
        case .none:
            break
        case .copyText(let text):
            ClipboardHistoryStore.shared.copyText(text)
            PerfLog.mark("calculator-result-copied")
            completeAction()
        case .restoreClipboard(let id):
            if ClipboardHistoryStore.shared.restore(id) {
                PerfLog.mark("clipboard-entry-restored")
                completeAction()
            } else {
                statusMessage = "Couldn’t restore that clipboard item"
            }
        case .openWorkspace(let browser):
            NotificationCenter.default.post(name: .adhdOpenWorkspaceRequested, object: browser ? "browser" : nil)
            completeAction()
        }
    }

    static let shelfKeywords: Set<String> = ["files", "file", "shelf"]
    static let thoughtsKeywords: Set<String> = ["thoughts", "thought", "notes"]

    /// Tags the just-saved thought, then resets the notch like any finished action.
    func tagPendingThought(_ trigger: ThoughtTrigger) {
        guard let thought = thoughtAwaitingTrigger else { return }
        thoughtAwaitingTrigger = nil
        do {
            try captureThought.setTrigger(trigger, on: thought)
            PerfLog.mark("thought-trigger-tagged trigger=\(trigger.rawValue)")
        } catch {
            PerfLog.error("Could not save thought trigger: \(error.localizedDescription)")
        }
        completeAction()
    }

    /// Leaves the thought untagged. Esc also resets the notch; collapsing already did.
    func skipTrigger(collapse: Bool) {
        guard thoughtAwaitingTrigger != nil else { return }
        thoughtAwaitingTrigger = nil
        PerfLog.mark("thought-trigger-skipped")
        if collapse { completeAction() }
    }
    private static let clipboardKeywords = ["clipboard", "clip", "cb"]

    /// "clip", "clipboard" or "cb" list the history; "clip foo" filters it.
    private static func clipboardFilter(in lowered: String) -> String? {
        for keyword in clipboardKeywords {
            if lowered == keyword { return "" }
            if lowered.hasPrefix(keyword + " ") { return String(lowered.dropFirst(keyword.count + 1)) }
        }
        return nil
    }
    private static let terminalWorkspaceKeywords: Set<String> = ["w", "ws", "workspace", "term", "terminal"]
    private static let browserWorkspaceKeywords: Set<String> = ["dia", "browser", "safari", "web"]

    private func completeAction() {
        completedActionCount += 1
        PerfLog.mark("universal-search-action-completed")
    }

    private func setResults(_ newResults: [UniversalSearchResult]) {
        results = newResults
        selectedIndex = 0
    }

    private struct RankedResult {
        let result: UniversalSearchResult
        let score: Double
    }

    private static func searchTerms(from query: String) -> [String] {
        let normalized = query.lowercased()
        let prefixes = ["open ", "launch ", "app ", "settings ", "setting "]
        var cleaned = query
        if let prefix = prefixes.first(where: normalized.hasPrefix) {
            cleaned = String(query.dropFirst(prefix.count))
        }
        return cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func score(_ terms: [String], against candidate: String) -> Double? {
        guard !terms.isEmpty, terms.joined().count >= 2 else { return nil }
        let words = candidate
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        guard !words.isEmpty else { return nil }

        let similarities = terms.map { term -> Double in
            let foldedTerm = term.folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: nil
            )
            return words.map { word in
                if word == foldedTerm { return 1.0 }
                if word.hasPrefix(foldedTerm) || foldedTerm.hasPrefix(word) { return 0.92 }

                let queryCharacters = Array(foldedTerm)
                var unmatchedCharacters = Array(word)
                var sharedCharacterCount = 0
                for character in queryCharacters {
                    if let index = unmatchedCharacters.firstIndex(of: character) {
                        unmatchedCharacters.remove(at: index)
                        sharedCharacterCount += 1
                    }
                }
                let characterCoverage = Double(sharedCharacterCount) / Double(queryCharacters.count)
                let similarity = jaroWinkler(foldedTerm, word)
                return characterCoverage >= 0.72 && similarity >= 0.82 ? similarity : 0
            }.max() ?? 0
        }

        guard similarities.allSatisfy({ $0 >= 0.72 }) else { return nil }
        let average = similarities.reduce(0, +) / Double(similarities.count)
        let joinedQuery = terms.joined().lowercased()
        let joinedName = words.joined().lowercased()
        let exactBonus = joinedName == joinedQuery ? 25.0 : 0
        return average * 100 + exactBonus
    }

    /// Jaro-Winkler favors close spellings and shared prefixes, as in common launcher search.
    private static func jaroWinkler(_ lhs: String, _ rhs: String) -> Double {
        let left = Array(lhs)
        let right = Array(rhs)
        guard !left.isEmpty, !right.isEmpty else { return left == right ? 1 : 0 }
        if left == right { return 1 }

        let matchDistance = max(max(left.count, right.count) / 2 - 1, 0)
        var leftMatched = Array(repeating: false, count: left.count)
        var rightMatched = Array(repeating: false, count: right.count)
        var matches = 0

        for leftIndex in left.indices {
            let lowerBound = max(0, leftIndex - matchDistance)
            let upperBound = min(leftIndex + matchDistance + 1, right.count)
            guard lowerBound < upperBound else { continue }

            for rightIndex in lowerBound..<upperBound where !rightMatched[rightIndex] {
                guard left[leftIndex] == right[rightIndex] else { continue }
                leftMatched[leftIndex] = true
                rightMatched[rightIndex] = true
                matches += 1
                break
            }
        }

        guard matches > 0 else { return 0 }
        let matchedLeft = left.indices.compactMap { leftMatched[$0] ? left[$0] : nil }
        let matchedRight = right.indices.compactMap { rightMatched[$0] ? right[$0] : nil }
        let transpositions = zip(matchedLeft, matchedRight)
            .filter { $0.0 != $0.1 }
            .count / 2
        let matchCount = Double(matches)
        let jaro = (
            matchCount / Double(left.count)
                + matchCount / Double(right.count)
                + (matchCount - Double(transpositions)) / matchCount
        ) / 3

        let prefixLength = zip(left, right)
            .prefix(while: { $0.0 == $0.1 })
            .prefix(4)
            .count
        return jaro + Double(prefixLength) * 0.1 * (1 - jaro)
    }

    private static func quotedThought(in query: String) -> String? {
        guard query.count >= 2, query.first == "\"", query.last == "\"" else { return nil }
        let text = String(query.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func webURL(from query: String) -> URL? {
        let candidate = query.contains("://") ? query : "https://\(query)"
        guard !query.contains(where: \.isWhitespace),
              let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host,
              host.contains(".")
        else { return nil }
        return components.url
    }

    private static func webSearchURL(for query: String) -> URL {
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.url!
    }
}

/// Stores lightweight local search and app-activation counts for ranking suggestions.
@MainActor
private final class ApplicationUsageStore {
    static let shared = ApplicationUsageStore()

    private struct Counts: Codable {
        var searches = 0
        var uses = 0
        var opens = 0
    }

    private let defaultsKey = "universal-search.application-usage.v1"
    private var countsByApplication: [String: Counts]
    private var activationObserver: NSObjectProtocol?

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([String: Counts].self, from: data) {
            countsByApplication = decoded
        } else {
            countsByApplication = [:]
        }

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                let bundleIdentifier = application.bundleIdentifier
            else { return }

            Task { @MainActor [weak self] in
                self?.recordUse(for: bundleIdentifier)
            }
        }
    }

    func rankingBoost(for key: String) -> Double {
        guard let counts = countsByApplication[key] else { return 0 }
        let weightedCount = Double(counts.searches)
            + Double(counts.uses) * 2
            + Double(counts.opens) * 3
        return min(log1p(weightedCount) * 2, 12)
    }

    func recordSearch(for key: String) {
        countsByApplication[key, default: Counts()].searches += 1
        persist()
        PerfLog.mark("universal-search-app-selected")
    }

    func recordOpen(for key: String) {
        countsByApplication[key, default: Counts()].opens += 1
        persist()
        PerfLog.mark("universal-search-app-opened")
    }

    private func recordUse(for bundleIdentifier: String) {
        countsByApplication[bundleIdentifier, default: Counts()].uses += 1
        persist()
        PerfLog.mark("universal-search-app-activated")
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(countsByApplication) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}
