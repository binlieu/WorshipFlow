// MEDIA-004b: the real `LiveSourceBoundary`: finder and receiver on the NDI runtime the user installed, through the `NDIC` bridge (ADR-0010).
// The runtime is loaded with dlopen on first use and never linked or bundled; without it `availability` is `.runtimeMissing` and nothing else
// is affected. NDI® is a registered trademark of Vizrt NDI AB.
//
// Threads and limits (the rules the brief names):
//  - One thread per running finder and one per open receiver. Nothing else runs: no timer, no thread while no picker is open and no receiver is open.
//  - `openReceiver` and `close` never block. The receiver is created and destroyed on its own capture thread. `close` only sets a flag; the thread
//    notices within `captureTimeout` (0.1 s) plus the time the library needs to free what it holds, then ends.
//  - A library call that hangs (a capture that never returns) holds only that one thread. The main thread, the render thread and Stop never wait for
//    it; the thread is abandoned for as long as the library holds it (with its NDI receiver, a small fixed amount of memory), and the process can
//    still quit. A finder behaves the same with its 0.5 s wait.
//  - The render thread only calls `latestPixelBuffer`, which takes a lock for the swap of one reference (see `LiveFrameBox`).
//  - Frames: one copy per frame, on the capture thread, from the library's frame into a pooled BGRA pixel buffer (premultiplying alpha); the library's
//    frame is given back at once. A newer frame replaces an older one. A frame the pool cannot serve (the limit of buffers is reached) is dropped.
//  - Interlaced and non-square-pixel frames are shown as the library gives them: whole frames (no separate fields are asked for), fields woven as
//    sent, the picture aspect ratio ignored. There is no deinterlacing.
import Foundation
import CoreVideo
import Domain
import NDIC

public final class NDILiveSources: LiveSourceBoundary, @unchecked Sendable {
    /// How long one capture call waits, and so how quickly a closed receiver's thread ends.
    public static let captureTimeout: UInt32 = 100
    /// How long the finder waits for a change, and so how quickly a stopped finder's thread ends.
    public static let finderTimeout: UInt32 = 500

    private let clock: @Sendable () -> Double
    private let runtimeStatus: @Sendable () -> NDIBLoadStatus

    public convenience init(clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.init(clock: clock, runtimeStatus: { NDIBRuntimeStatus() })
    }

    init(clock: @escaping @Sendable () -> Double, runtimeStatus: @escaping @Sendable () -> NDIBLoadStatus) {
        self.clock = clock
        self.runtimeStatus = runtimeStatus
    }

    public var availability: LiveSourceAvailability { Self.availability(for: runtimeStatus()) }

    /// What a load result means for the operator.
    static func availability(for status: NDIBLoadStatus) -> LiveSourceAvailability {
        let redist = String(cString: NDIBRedistributableURL())
        let tools = String(cString: NDIBToolsURL())
        let get = "Get the NDI® runtime from \(redist) (more about NDI® software: \(tools))."
        switch status {
        case NDIBLoadStatusOK:
            return .available
        case NDIBLoadStatusMissing:
            return .runtimeMissing(downloadText: "The NDI® runtime was not found in /usr/local/lib. \(get)")
        case NDIBLoadStatusUnreadable:
            return .runtimeMissing(downloadText: "The NDI® runtime on this Mac could not be loaded. Install it again. \(get)")
        case NDIBLoadStatusTooOld:
            return .runtimeMissing(downloadText: "The NDI® runtime on this Mac is older than the version WorshipFlow needs (NDI 6). \(get)")
        case NDIBLoadStatusUnsupportedCPU:
            return .runtimeMissing(downloadText: "The NDI® runtime on this Mac says it does not support this processor. \(get)")
        default:
            return .runtimeMissing(downloadText: get)
        }
    }

    public func makeFinder() -> any LiveSourceFinder {
        NDILiveFinder(available: availability == .available)
    }

    public func openReceiver(sourceName: String) throws -> any LiveSourceReceiver {
        if case .runtimeMissing(let text) = availability { throw LiveSourceError.runtimeMissing(text) }
        return NDILiveReceiver(sourceName: sourceName, clock: clock)
    }
}

// MARK: Finder

final class NDILiveFinder: LiveSourceFinder, @unchecked Sendable {
    private let lock = NSLock()
    private let available: Bool
    private var generation = 0
    private var continuation: AsyncStream<[LiveSourceInfo]>.Continuation?
    private var runningThreads = 0

    init(available: Bool) { self.available = available }

    /// Threads that have been started and have not yet ended (a stopped finder's thread ends within `finderTimeout`).
    var activeThreadCount: Int { lock.lock(); defer { lock.unlock() }; return runningThreads }

    func start() -> AsyncStream<[LiveSourceInfo]> {
        stop()
        let (stream, continuation) = AsyncStream<[LiveSourceInfo]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        guard available else {
            continuation.yield([])
            continuation.finish()
            return stream
        }
        lock.lock()
        generation += 1
        let mine = generation
        self.continuation = continuation
        runningThreads += 1
        lock.unlock()
        let thread = Thread { [self] in
            run(generation: mine, continuation: continuation)
            lock.lock(); runningThreads -= 1; lock.unlock()
        }
        thread.name = "WorshipFlow.ndiFinder"
        thread.qualityOfService = .utility
        thread.start()
        return stream
    }

    func stop() {
        lock.lock()
        generation += 1
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.finish()
    }

    private func isCurrent(_ mine: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return generation == mine }

    private func run(generation mine: Int, continuation: AsyncStream<[LiveSourceInfo]>.Continuation) {
        guard let finder = NDIBFinderCreate() else {
            continuation.yield([])
            continuation.finish()
            return
        }
        defer { NDIBFinderDestroy(finder) }
        var last: [LiveSourceInfo]?
        func publish() {
            let list = Self.currentList(finder)
            if list != last { last = list; continuation.yield(list) }
        }
        publish()                                    // the whole current list first, at once (it may still be empty)
        while isCurrent(mine) {
            if NDIBFinderWait(finder, NDILiveSources.finderTimeout), isCurrent(mine) { publish() }
        }
    }

    private static func currentList(_ finder: OpaquePointer) -> [LiveSourceInfo] {
        let count = NDIBFinderRefresh(finder)
        var seen = Set<String>()
        var list: [LiveSourceInfo] = []
        for i in 0..<count {
            guard let namePointer = NDIBFinderSourceName(finder, i) else { continue }
            let name = String(cString: namePointer)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            let url = NDIBFinderSourceURL(finder, i).map { String(cString: $0) }
            list.append(LiveSourceInfo(name: name, address: (url?.isEmpty ?? true) ? nil : url))
        }
        return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: Receiver

final class NDILiveReceiver: LiveSourceReceiver, @unchecked Sendable {
    let sourceName: String
    private let clock: @Sendable () -> Double
    private let frames = LiveFrameBox()
    private let pool: LiveFramePool
    private let lock = NSLock()
    private var rule = LiveStateRule()
    private var closed = false
    private var onState: (@Sendable (LiveSourceState) -> Void)?
    private var stopped = false
    private let stoppedSignal = DispatchSemaphore(value: 0)
    private var dropped = 0
    private var unsupported = 0

    init(sourceName: String, clock: @escaping @Sendable () -> Double, pool: LiveFramePool = LiveFramePool()) {
        self.sourceName = sourceName
        self.clock = clock
        self.pool = pool
        let thread = Thread { [self] in
            run()
            lock.lock(); stopped = true; lock.unlock()
            stoppedSignal.signal()
        }
        thread.name = "WorshipFlow.ndiReceiver"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    // MARK: Capture thread

    private var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    private func run() {
        guard let handle = NDIBReceiverCreate(sourceName) else { return }     // never found: the receiver stays `connecting`
        defer { NDIBReceiverDestroy(handle) }
        var frame = NDIBVideoFrame()
        while !isClosed {
            switch NDIBReceiverCapture(handle, NDILiveSources.captureTimeout, &frame) {
            case NDIBCaptureVideo:
                deliver(frame)
                NDIBReceiverReleaseVideo(handle)
                transition(to: { $0.frameArrived(at: $1) })
            case NDIBCaptureError:
                lock.lock(); unsupported += 1; lock.unlock()
            default:
                let connections = Int(NDIBReceiverConnections(handle))
                transition(to: { $0.observe(connections: connections, at: $1) })
            }
        }
    }

    /// Copies the library's frame once into a pooled buffer and publishes it as the newest.
    private func deliver(_ frame: NDIBVideoFrame) {
        guard let source = frame.data, let buffer = pool.makeBuffer(width: Int(frame.width), height: Int(frame.height)) else {
            lock.lock(); dropped += 1; lock.unlock()
            return
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            LiveFrameCopy.copy(from: source, sourceStride: Int(frame.lineStride), to: base, destinationStride: CVPixelBufferGetBytesPerRow(buffer),
                               width: Int(frame.width), height: Int(frame.height),
                               alpha: frame.pixelKind == NDIBPixelKindBGRA ? .straight : .opaque)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var rate: Double?
        if frame.frameRateN > 0, frame.frameRateD > 0 { rate = Double(frame.frameRateN) / Double(frame.frameRateD) }
        frames.store(buffer, frameRate: rate)
    }

    private func transition(to change: (inout LiveStateRule, Double) -> LiveSourceState?) {
        let now = clock()
        lock.lock()
        guard !closed, let new = change(&rule, now) else { lock.unlock(); return }
        let handler = onState
        lock.unlock()
        handler?(new)
    }

    // MARK: LiveSourceReceiver

    func snapshot() -> LiveSourceSnapshot {
        let c = frames.counters()
        lock.lock(); defer { lock.unlock() }
        return LiveSourceSnapshot(state: rule.state, width: c.width, height: c.height, frameRate: c.frameRate,
                                  framesReceived: c.received, framesReplacedBeforeShown: c.replacedBeforeShown, isClosed: closed)
    }

    func latestPixelBuffer() -> CVPixelBuffer? { frames.take() }

    func setOnStateChange(_ handler: (@Sendable (LiveSourceState) -> Void)?) {
        lock.lock(); onState = handler; lock.unlock()
    }

    func close() {
        lock.lock()
        closed = true
        onState = nil
        lock.unlock()
    }

    // MARK: Tests and diagnostics

    /// Frames dropped because no pooled buffer could be had, and frames the library gave that could not be shown.
    var droppedFrames: Int { lock.lock(); defer { lock.unlock() }; return dropped }
    var unshowableFrames: Int { lock.lock(); defer { lock.unlock() }; return unsupported }
    /// True once the capture thread has ended and the library's receiver is destroyed.
    var threadHasEnded: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
}
