import AppKit
import Foundation
import UniformTypeIdentifiers

/// Converts Finder drag providers into durable shelf references.
@MainActor
enum ShelfDropService {
    static func items(from providers: [NSItemProvider]) async -> [FileShelfItem] {
        var items: [FileShelfItem] = []

        for url in await fileURLs(from: providers) {
            if let item = FileShelfItem(url: url) {
                items.append(item)
            } else {
                PerfLog.warning("Could not create a shelf reference for a dropped file")
            }
        }

        return items
    }

    static func fileURLs(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            if let url = await fileURL(from: provider) {
                urls.append(url)
            } else {
                PerfLog.warning("A dropped item did not provide a file URL")
            }
        }
        return urls
    }

    /// Opens the system AirDrop picker for the dropped files. The person picks
    /// the recipient there; nothing is sent from here.
    static func airDrop(_ providers: [NSItemProvider]) async {
        let urls = await fileURLs(from: providers)
        guard !urls.isEmpty else { return }
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            PerfLog.warning("AirDrop is unavailable for the dropped files")
            return
        }
        service.perform(withItems: urls)
        PerfLog.mark("shelf-airdrop-opened count=\(urls.count)")
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(
                forTypeIdentifier: UTType.fileURL.identifier,
                options: nil
            ) { item, error in
                if let error {
                    PerfLog.warning("Could not read dropped file URL: \(error.localizedDescription)")
                }
                continuation.resume(returning: decodeFileURL(item))
            }
        }
    }

    nonisolated private static func decodeFileURL(_ item: NSSecureCoding?) -> URL? {
        if let url = item as? URL, url.isFileURL { return url }
        if let url = item as? NSURL, (url as URL).isFileURL { return url as URL }
        if let data = item as? Data {
            guard let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                return nil
            }
            return url
        }
        if let string = item as? String, let url = URL(string: string), url.isFileURL {
            return url
        }
        return nil
    }
}
