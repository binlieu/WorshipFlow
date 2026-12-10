// MEDIA-004a: the values a live source (a video that arrives over the network) is described with. Foundation only.
//
// A live source is a media-bin item of kind `live`. Its stored `path` holds the source's name, verbatim (no file, no bookmark, no duration, no marks);
// `MediaAsset.liveSourceName` reads it. This file holds what the finder, the receiver and the operator interface agree on. The frames themselves
// (CoreVideo) and the finder and receiver types live in MediaEngine, so Domain stays free of media frameworks (ADR-0010).
import Foundation

/// One source the finder reports.
public struct LiveSourceInfo: Sendable, Equatable, Hashable, Identifiable {
    /// The name the source announces itself with. The name is what a media item stores and what a receiver looks for.
    public var name: String
    /// A network address or group, when the finder gives one. Display only: never stored with the media item.
    public var address: String?
    public var group: String?
    public var id: String { name }

    public init(name: String, address: String? = nil, group: String? = nil) {
        self.name = name
        self.address = address
        self.group = group
    }
}

/// How one receiver is doing. Times are seconds on the monotonic clock the receiver was given.
public enum LiveSourceState: Sendable, Equatable {
    /// Looking for the source, or waiting for its first frame.
    case connecting
    case receiving
    /// Frames were arriving and the source went away (or never came back after a restart). The last frame is kept.
    case lost(since: Double)
}

/// Whether live sources can be used in this build.
public enum LiveSourceAvailability: Sendable, Equatable {
    case available
    /// The network video runtime the user installs is not on this Mac. Carries the words that say where to get it.
    case runtimeMissing(downloadText: String)
    /// This build has no bridge to a network video runtime (nothing in it can connect).
    case notBuilt
}

/// What the source finder offers: a changing list, started and stopped explicitly. Nothing runs between `stop` and the next `start`.
public protocol LiveSourceFinder: Sendable {
    /// Starts looking. The stream delivers the whole current list, first at once and then after each change. It ends after `stop`.
    func start() -> AsyncStream<[LiveSourceInfo]>
    func stop()
}

/// What the operator is told about one live item. A value: the registry fills it in, the model keeps it, the views print `operatorText`.
public struct LiveSourceStatus: Sendable, Equatable {
    public var sourceName: String
    public var state: LiveSourceState
    /// A frame has arrived at least once since the receiver opened.
    public var hasReceived: Bool
    /// When the receiver opened (monotonic seconds): a source that has not shown up for `notFoundAfter` seconds is "not found".
    public var openedAt: Double
    public var width: Int?
    public var height: Int?
    public var frameRate: Double?

    /// How long a receiver looks before the operator is told the source was not found.
    public static let notFoundAfter = 5.0

    public init(sourceName: String, state: LiveSourceState, hasReceived: Bool, openedAt: Double, width: Int? = nil, height: Int? = nil, frameRate: Double? = nil) {
        self.sourceName = sourceName
        self.state = state
        self.hasReceived = hasReceived
        self.openedAt = openedAt
        self.width = width
        self.height = height
        self.frameRate = frameRate
    }

    /// True when the operator should be told something is wrong: the source was lost, or was never found.
    public func needsAttention(at now: Double) -> Bool {
        switch state {
        case .receiving: return false
        case .lost: return true
        case .connecting: return now - openedAt >= Self.notFoundAfter
        }
    }

    /// A short state word for the bin badge.
    public func badge(at now: Double) -> String {
        switch state {
        case .receiving: return "Live"
        case .lost: return "Lost"
        case .connecting: return needsAttention(at: now) ? "Not found" : "Connecting"
        }
    }

    /// The sentence the operator reads in Show and in the Media tab, or nil while the source is fine. Names the source; a lost one says how long ago.
    public func operatorText(at now: Double) -> String? {
        switch state {
        case .receiving:
            return nil
        case .lost(let since):
            return "Source lost: \"\(sourceName)\" stopped \(Self.ago(max(0, now - since))). The screens keep its last picture; it comes back by itself when the source returns."
        case .connecting:
            guard needsAttention(at: now) else { return nil }
            return "Source not found: \"\(sourceName)\" has not been seen on the network. The screens show nothing from it; it comes back by itself when the source appears."
        }
    }

    /// "12 s ago", "3 min ago", "2 h ago".
    public static func ago(_ seconds: Double) -> String {
        let s = Int(seconds.isFinite ? seconds : 0)
        if s < 60 { return "\(s) s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }
}

/// What the Media tab offers for adding a live source, from what the build can do. A build that cannot connect offers nothing.
public struct LiveSourceEntry: Sendable, Equatable {
    public var isShown: Bool
    /// Shown beside the entry when the runtime is missing; nil otherwise.
    public var message: String?
    /// The words that say where to download the runtime (text, not a link this task opens).
    public var linkText: String?

    public init(availability: LiveSourceAvailability) {
        switch availability {
        case .available: isShown = true; message = nil; linkText = nil
        case .runtimeMissing(let text):
            isShown = true
            message = LiveSourceNotice.runtimeMissingMessage
            linkText = text
        case .notBuilt: isShown = false; message = nil; linkText = nil
        }
    }

    /// Whether the entry can start the picker (a missing runtime shows the message instead).
    public var isEnabled: Bool { isShown && message == nil }
}

/// The words that say a live source works with NDI® (ADR-0010, MEDIA-004b). The visible name of the feature stays "live source"; NDI® is named only
/// where the source is chosen or added, always with the mark on first use, with NDI's trademark line near it and a link to NDI's site. "NDI®" is
/// never part of a product or feature name of ours.
public enum LiveSourceNotice {
    public static let trademarkLine = "NDI® is a registered trademark of Vizrt NDI AB."
    public static let siteURL = URL(string: "https://ndi.video")!
    public static let entryTitle = "Add live source"
    public static let pickerTitle = "Add live source (NDI®)"
    public static let pickerIntro = "A live source is video that arrives over the network from a sender that works with NDI®. It plays where a video plays; it has no sound here yet."
    public static let buttonHelp = "Add a live source: video that arrives over the network from an NDI® sender. It plays where a video plays."
    public static let runtimeMissingMessage = "Live sources (NDI®) need the NDI® runtime, which is not installed on this Mac."

    /// Every sentence above that names NDI, for the test that its first use carries the mark.
    public static var allTexts: [String] { [trademarkLine, pickerTitle, pickerIntro, buttonHelp, runtimeMissingMessage] }
}

extension MediaAsset {
    /// The source name of a live item, nil for any other kind.
    public var liveSourceName: String? { kind == .live ? path : nil }
}
