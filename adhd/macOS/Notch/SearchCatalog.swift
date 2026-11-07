import Foundation

/// Everything universal search can launch: applications and System Settings panes.
///
/// The scan strategy follows TinyCast's launcher (its default folders, one level of
/// subfolders, apps embedded in other apps, and Settings panes found as ExtensionKit
/// `.appex` bundles); the code here is written independently.
enum SearchCatalog {
    struct Application: Sendable {
        let name: String
        let url: URL
        let bundleIdentifier: String?

        var usageKey: String { bundleIdentifier ?? url.standardizedFileURL.path }
    }

    struct SettingsPane: Sendable {
        let title: String
        let aliases: [String]
        let url: URL
    }

    // MARK: Applications

    private static let applicationFolders = [
        "/Applications",
        "/System/Applications",
        "/System/Library/CoreServices/Applications",
        // Cryptex-delivered system apps (Safari lives here; /Applications has a hidden link).
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
        "~/Applications"
    ]
    /// Single apps outside those folders that people still launch by name.
    private static let standaloneApplications = ["/System/Library/CoreServices/Finder.app"]
    /// Apps shipped inside other apps, e.g. Simulator and Instruments inside Xcode.
    private static let embeddedApplicationFolders = ["Contents/Applications", "Contents/Developer/Applications"]

    nonisolated static func scanApplications() -> [Application] {
        var bundles: [URL] = standaloneApplications.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .flatMap(withEmbedded)
        for folder in applicationFolders {
            let path = (folder as NSString).expandingTildeInPath
            bundles += applicationBundles(in: URL(fileURLWithPath: path, isDirectory: true), subfolderDepth: 1)
        }

        var seen = Set<String>()
        return bundles.compactMap { url -> Application? in
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard seen.insert(resolved).inserted else { return nil }
            let name = (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName)
                .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
                ?? url.deletingPathExtension().lastPathComponent
            return Application(name: name, url: url, bundleIdentifier: Bundle(url: url)?.bundleIdentifier)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// `.app` bundles in `folder`, descending `subfolderDepth` levels into plain folders
    /// (e.g. /Applications/Utilities, vendor folders) but never into an app itself.
    private static func applicationBundles(in folder: URL, subfolderDepth: Int) -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return items.flatMap { item -> [URL] in
            if item.pathExtension == "app" { return withEmbedded(item) }
            guard subfolderDepth > 0,
                  (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { return [] }
            return applicationBundles(in: item, subfolderDepth: subfolderDepth - 1)
        }
    }

    private static func withEmbedded(_ app: URL) -> [URL] {
        [app] + embeddedApplicationFolders.flatMap {
            applicationBundles(in: app.appendingPathComponent($0), subfolderDepth: 0)
        }
    }

    // MARK: System Settings panes

    private static let settingsExtensionsFolder = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")
    private static let settingsExtensionPoint = "com.apple.Settings.extension.ui"

    /// Panes whose bundle carries an internal name instead of a display name.
    private static let paneTitleOverrides: [String: String] = [
        "com.apple.Battery-Settings.extension": "Battery",
        "com.apple.HeadphoneSettings": "Headphones"
    ]

    /// Extra words people type for a pane, keyed by the pane's lowercased title.
    private static let paneAliases: [String: [String]] = [
        "appearance": ["theme", "dark mode", "light mode"],
        "bluetooth": ["devices", "wireless"],
        "displays": ["display", "screen", "monitor", "resolution", "arrangement"],
        "keyboard": ["key repeat", "input source", "keyboard shortcuts"],
        "network": ["internet", "ethernet"],
        "wi-fi": ["wifi", "wireless", "internet"],
        "notifications": ["alerts", "banners"],
        "privacy & security": ["privacy", "permissions", "security"],
        "sound": ["audio", "output", "input", "volume"],
        "trackpad": ["gestures", "pointer"],
        "battery": ["power", "energy"],
        "general": ["about", "software update", "storage"],
        "desktop & dock": ["dock", "mission control", "hot corners", "stage manager"],
        "lock screen": ["screen saver", "password"],
        "users & groups": ["accounts", "login items"]
    ]

    nonisolated static func scanSettingsPanes() -> [SettingsPane] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: settingsExtensionsFolder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var seenTitles = Set<String>()
        return items.compactMap { url -> SettingsPane? in
            guard url.pathExtension == "appex",
                  let bundle = Bundle(url: url),
                  let info = bundle.infoDictionary,
                  isSettingsPane(info),
                  let bundleIdentifier = bundle.bundleIdentifier,
                  let link = URL(string: "x-apple.systempreferences:\(bundleIdentifier)")
            else { return nil }

            let localized = bundle.localizedInfoDictionary
            let title = paneTitleOverrides[bundleIdentifier] ?? (localized?["CFBundleDisplayName"]
                ?? info["CFBundleDisplayName"] ?? localized?["CFBundleName"] ?? info["CFBundleName"]) as? String
            guard let title, !title.isEmpty, seenTitles.insert(title.lowercased()).inserted else { return nil }
            // Apple titles use U+2011 (non-breaking hyphen), e.g. "Wi‑Fi"; key aliases on a plain hyphen.
            let key = title.lowercased().replacingOccurrences(of: "\u{2011}", with: "-")
            return SettingsPane(title: title, aliases: paneAliases[key] ?? [], url: link)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private static func isSettingsPane(_ info: [String: Any]) -> Bool {
        let extensionKit = (info["EXAppExtensionAttributes"] as? [String: Any])?["EXExtensionPointIdentifier"] as? String
        let legacy = (info["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String
        return extensionKit == settingsExtensionPoint || legacy == settingsExtensionPoint
    }
}
