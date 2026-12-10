// MEDIA-004a: THE NDI BOUNDARY of ADR-0010. Everything the app knows about live (network) video sources goes through these types: a finder (which
// sources exist), a receiver (the frames of one named source), an availability value, and one frame box. The real bridge to the user's installed
// NDI runtime is a later task and will implement `LiveSourceBoundary`; this task builds the path against `FakeLiveSources` and `NotBuiltLiveSources`.
// There is no NDI header, library or network call in this folder.
//
// Rules for an implementation: `openReceiver` and `close` never block (a stalled receiver must not stop the render thread, the main thread or Stop);
// a newer frame replaces an older one (`LiveFrameBox`), nothing queues; `latestPixelBuffer` only looks up.
import Foundation
import CoreVideo
import Domain

/// What a receiver says about itself. Counters are since it opened.
public struct LiveSourceSnapshot: Sendable, Equatable {
    public var state: LiveSourceState
    /// Size and rate of the newest frame, nil before the first one.
    public var width: Int?
    public var height: Int?
    public var frameRate: Double?
    public var framesReceived: Int
    /// Frames that a newer frame replaced before anything looked them up.
    public var framesReplacedBeforeShown: Int
    public var isClosed: Bool
    public var hasReceived: Bool { framesReceived > 0 }

    public init(state: LiveSourceState, width: Int? = nil, height: Int? = nil, frameRate: Double? = nil,
                framesReceived: Int = 0, framesReplacedBeforeShown: Int = 0, isClosed: Bool = false) {
        self.state = state
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.framesReceived = framesReceived
        self.framesReplacedBeforeShown = framesReplacedBeforeShown
        self.isClosed = isClosed
    }
}

/// The frames of one named source.
public protocol LiveSourceReceiver: AnyObject, Sendable {
    var sourceName: String { get }
    func snapshot() -> LiveSourceSnapshot
    /// The newest BGRA frame, or nil before the first. Only looks up: no waiting, no copying.
    func latestPixelBuffer() -> CVPixelBuffer?
    /// Called (on any thread) when the state changes, never per frame. Nil removes the handler.
    func setOnStateChange(_ handler: (@Sendable (LiveSourceState) -> Void)?)
    /// Stops receiving and releases everything. Never blocks, safe to call twice.
    func close()
}

public enum LiveSourceError: Error, Sendable, Equatable {
    /// This build has no bridge to a network video runtime.
    case notBuilt
    /// The runtime is not installed; carries the words that say where to get it.
    case runtimeMissing(String)
}

/// Finds sources and opens receivers. One real implementation (later) and one fake.
public protocol LiveSourceBoundary: Sendable {
    var availability: LiveSourceAvailability { get }
    /// A finder that is not running yet. Nothing looks at the network until `start`.
    func makeFinder() -> any LiveSourceFinder
    /// Opens a receiver for the named source. The source need not exist yet: the receiver then stays `connecting`. Throws when this build cannot
    /// connect at all.
    func openReceiver(sourceName: String) throws -> any LiveSourceReceiver
}

/// What this build has until the bridge exists: it says so, finds nothing and opens nothing.
public struct NotBuiltLiveSources: LiveSourceBoundary {
    public init() {}
    public var availability: LiveSourceAvailability { .notBuilt }
    public func makeFinder() -> any LiveSourceFinder { NotBuiltFinder() }
    public func openReceiver(sourceName: String) throws -> any LiveSourceReceiver { throw LiveSourceError.notBuilt }

    private struct NotBuiltFinder: LiveSourceFinder {
        func start() -> AsyncStream<[LiveSourceInfo]> { AsyncStream { $0.yield([]); $0.finish() } }
        func stop() {}
    }
}

/// The newest frame of a receiver, shared between the thread that receives and the threads that draw. A newer frame replaces the older one; the lock is
/// held only to swap a reference. A frame is "shown" once a lookup has returned it.
public final class LiveFrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?
    private var shown = true
    private var received = 0
    private var replaced = 0
    private var rate: Double?

    public init() {}

    public func store(_ frame: CVPixelBuffer, frameRate: Double? = nil) {
        lock.lock()
        if !shown, buffer != nil { replaced += 1 }
        buffer = frame
        shown = false
        received += 1
        if let frameRate { rate = frameRate }
        lock.unlock()
    }

    /// The newest frame, marking it shown.
    public func take() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        if buffer != nil { shown = true }
        return buffer
    }

    public func counters() -> (received: Int, replacedBeforeShown: Int, width: Int?, height: Int?, frameRate: Double?) {
        lock.lock(); defer { lock.unlock() }
        return (received, replaced, buffer.map { CVPixelBufferGetWidth($0) }, buffer.map { CVPixelBufferGetHeight($0) }, rate)
    }
}
