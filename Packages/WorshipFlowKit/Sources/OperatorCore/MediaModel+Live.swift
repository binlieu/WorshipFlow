// MEDIA-004a: live sources in the media bin. A live item is a bin item of kind `live` whose stored `path` is the source's name; it plays where a video
// plays. This file adds the item to the bin, keeps what the receivers report (never taking a layer away: a lost source holds its last frame), and
// words what the operator is told. Foundation and Domain only.
import Foundation
import Domain
import Persistence

extension MediaModel {
    /// The longest source name kept.
    public static let maxLiveSourceNameLength = 256

    /// Adds a live source to the bin by the name it announces. The same name returns the item already there. The source need not be on the network now:
    /// the item then reports "not found" until it is. Returns nil, with `lastError` set, when the name cannot be used.
    @discardableResult
    public func addLiveSource(named sourceName: String, label: String? = nil) async -> MediaAsset? {
        let source = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else {
            lastError = "Type the name of the live source, as it shows on the network, before adding it."
            return nil
        }
        guard source.count <= Self.maxLiveSourceNameLength else {
            lastError = "That live source name is longer than \(Self.maxLiveSourceNameLength) characters. Check that it is the name shown on the network."
            return nil
        }
        let shown = (label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = shown.isEmpty ? source : shown
        guard let added = await attempt("add the live source \"\(source)\" to the media bin", {
            try await self.store.addMediaAsset(name: name, kind: .live, path: source, bookmark: nil, duration: nil, pixelWidth: nil, pixelHeight: nil)
        }) else { return nil }
        await reload()
        return added
    }

    /// The registry's report for one live item: nil when nothing uses it any more. Never changes a layer: the screens keep the last picture of a lost source.
    public func setLiveStatus(_ status: LiveSourceStatus?, for id: UUID) {
        if let status {
            if liveStatuses[id] != status { liveStatuses[id] = status }
        } else if liveStatuses[id] != nil {
            liveStatuses[id] = nil
        }
    }

    /// One sentence per live item that is lost or was never found, for Show and the Media tab. Empty when every live item in use is fine. `now` is the
    /// monotonic clock the receivers were given.
    public func liveNotices(at now: Double) -> [LiveNotice] {
        liveStatuses.compactMap { id, status in
            guard let text = status.operatorText(at: now) else { return nil }
            return LiveNotice(assetID: id, itemName: asset(id)?.name ?? status.sourceName, text: text)
        }.sorted { ($0.itemName, $0.assetID.uuidString) < ($1.itemName, $1.assetID.uuidString) }
    }

    /// The bin badge for a live item ("Live", "Lost", "Not found", "Connecting"), or "Live source" when nothing uses it and so nothing is known.
    public func liveBadge(for id: UUID, at now: Double) -> String {
        liveStatuses[id]?.badge(at: now) ?? "Live source"
    }
}

/// A problem with one live item, ready to show.
public struct LiveNotice: Sendable, Equatable, Identifiable {
    public var assetID: UUID
    public var itemName: String
    public var text: String
    public var id: UUID { assetID }
}
