// MEDIA-004a: the picker behind "Add live source". It lists what the finder reports and takes a typed name for a source that is not listed. The
// finder runs only while the picker is open: `open()` starts it, `close()` stops it, and nothing else does. Foundation, Observation and Domain only.
import Foundation
import Observation
import Domain

@MainActor
@Observable
public final class LiveSourcePickerModel {
    public private(set) var sources: [LiveSourceInfo] = []
    public private(set) var isOpen = false
    /// The typed name for a source the list does not show.
    public var manualName = ""
    /// The words under the list when it is empty or the entry cannot be used; nil otherwise.
    public private(set) var note: String?

    @ObservationIgnored private let finder: any LiveSourceFinder
    @ObservationIgnored private var listening: Task<Void, Never>?
    public let entry: LiveSourceEntry

    public init(finder: any LiveSourceFinder, availability: LiveSourceAvailability) {
        self.finder = finder
        self.entry = LiveSourceEntry(availability: availability)
    }

    /// Starts the finder. Does nothing when the entry is not shown or cannot be used (a missing runtime shows its message instead).
    public func open() {
        guard entry.isEnabled else { note = entry.message; return }
        guard !isOpen else { return }
        isOpen = true
        note = "Looking for live sources on the network\u{2026}"
        let stream = finder.start()
        listening = Task { [weak self] in
            for await list in stream {
                guard let self, !Task.isCancelled else { return }
                self.sources = list
                self.note = list.isEmpty ? "No live sources found yet. Type the name of one below to add it anyway." : nil
            }
        }
    }

    /// Stops the finder and forgets the list.
    public func close() {
        guard isOpen else { return }
        isOpen = false
        listening?.cancel()
        listening = nil
        finder.stop()
        sources = []
        manualName = ""
        note = nil
    }

    /// The name the Add button would use: the typed one when there is one, else nothing.
    public var nameToAdd: String? {
        let text = manualName.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
