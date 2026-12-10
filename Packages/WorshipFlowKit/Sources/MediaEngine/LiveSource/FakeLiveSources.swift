// MEDIA-004a: a fake network video source. It needs no runtime and no network: sources are named in code, receivers produce numbered synthetic BGRA
// frames at a stated rate on their own thread (or one at a time by hand, for tests that count instead of waiting), a source can be dropped and brought
// back, and a source can be made to stall (its receiver's thread blocks, frames stop, the state stays `receiving` as a real stall would look).
// Used by tests, by Debug builds and by `--fake-live-source`.
import Foundation
import CoreVideo
import Domain

public final class FakeLiveSources: LiveSourceBoundary, @unchecked Sendable {
    private struct Entry { var info: LiveSourceInfo; var present: Bool }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var stalled: Set<String> = []
    private var receivers: [FakeLiveReceiver] = []
    private var finders: [FakeLiveFinder] = []
    private var opened = 0
    private var closedCount = 0
    private var startedFinders = 0

    let frameRate: Double
    let width: Int
    let height: Int
    let clock: @Sendable () -> Double
    let runsThreads: Bool

    /// - Parameters:
    ///   - frameRate: frames per second each receiver produces on its thread.
    ///   - runsThreads: false makes receivers produce only when `produceFrame(for:)` is called.
    public init(frameRate: Double = 30, width: Int = 64, height: Int = 36, runsThreads: Bool = true,
                clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.frameRate = frameRate > 0 ? frameRate : 30
        self.width = max(2, width)
        self.height = max(2, height)
        self.runsThreads = runsThreads
        self.clock = clock
    }

    public var availability: LiveSourceAvailability { .available }

    // MARK: The pretend network

    /// Puts a source on the network, or takes it off (`present: false` is a drop; `true` again brings it back).
    public func setSource(_ name: String, present: Bool = true, address: String? = nil) {
        lock.lock()
        if entries[name] == nil { order.append(name) }
        var entry = entries[name] ?? Entry(info: LiveSourceInfo(name: name, address: address), present: present)
        entry.present = present
        if let address { entry.info.address = address }
        entries[name] = entry
        let list = visibleLocked()
        let watchers = finders.filter(\.isRunning)
        let affected = receivers.filter { $0.sourceName == name }
        lock.unlock()
        for finder in watchers { finder.deliver(list) }
        for receiver in affected { receiver.sourceChanged() }
    }

    public func dropSource(_ name: String) { setSource(name, present: false) }

    /// Makes the source's receivers' threads block (or lets them go on). The state stays `receiving`: from outside a stall looks like silence.
    public func setStalled(_ name: String, _ on: Bool) {
        lock.lock()
        if on { stalled.insert(name) } else { stalled.remove(name) }
        let affected = receivers.filter { $0.sourceName == name }
        lock.unlock()
        if !on { for receiver in affected { receiver.wake() } }
    }

    private func visibleLocked() -> [LiveSourceInfo] { order.compactMap { entries[$0] }.filter(\.present).map(\.info) }

    func status(of name: String) -> (present: Bool, stalled: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (entries[name]?.present ?? false, stalled.contains(name))
    }

    /// Tests with `runsThreads: false`: every open receiver of the source produces one frame (or notices the source is gone). Returns how many receivers did.
    @discardableResult
    public func produceFrame(for name: String) -> Int {
        lock.lock(); let affected = receivers.filter { $0.sourceName == name }; lock.unlock()
        for receiver in affected { receiver.produce() }
        return affected.count
    }

    // MARK: Boundary

    public func makeFinder() -> any LiveSourceFinder {
        let finder = FakeLiveFinder(owner: self)
        return finder
    }

    public func openReceiver(sourceName: String) throws -> any LiveSourceReceiver {
        let receiver = FakeLiveReceiver(owner: self, sourceName: sourceName)
        lock.lock(); receivers.append(receiver); opened += 1; lock.unlock()
        if runsThreads { receiver.startThread() }
        return receiver
    }

    // MARK: Counters (tests and diagnostics)

    public var openReceiverCount: Int { lock.lock(); defer { lock.unlock() }; return receivers.count }
    public var totalReceiversOpened: Int { lock.lock(); defer { lock.unlock() }; return opened }
    public var totalReceiversClosed: Int { lock.lock(); defer { lock.unlock() }; return closedCount }
    public var runningFinderCount: Int { lock.lock(); defer { lock.unlock() }; return finders.filter(\.isRunning).count }
    public var totalFinderStarts: Int { lock.lock(); defer { lock.unlock() }; return startedFinders }

    func receiverClosed(_ receiver: FakeLiveReceiver) {
        lock.lock(); receivers.removeAll { $0 === receiver }; closedCount += 1; lock.unlock()
    }

    fileprivate func finderStarted(_ finder: FakeLiveFinder) -> [LiveSourceInfo] {
        lock.lock()
        if !finders.contains(where: { $0 === finder }) { finders.append(finder) }
        startedFinders += 1
        let list = visibleLocked()
        lock.unlock()
        return list
    }

    fileprivate func finderStopped(_ finder: FakeLiveFinder) {
        lock.lock(); finders.removeAll { $0 === finder }; lock.unlock()
    }

    /// The number a synthetic frame carries (its first eight bytes).
    public static func frameNumber(of buffer: CVPixelBuffer) -> UInt64 {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        return base.loadUnaligned(as: UInt64.self)
    }
}

final class FakeLiveFinder: LiveSourceFinder, @unchecked Sendable {
    private let lock = NSLock()
    private let owner: FakeLiveSources
    private var continuation: AsyncStream<[LiveSourceInfo]>.Continuation?

    init(owner: FakeLiveSources) { self.owner = owner }

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return continuation != nil }

    func start() -> AsyncStream<[LiveSourceInfo]> {
        stop()
        let (stream, continuation) = AsyncStream<[LiveSourceInfo]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        lock.lock(); self.continuation = continuation; lock.unlock()
        continuation.yield(owner.finderStarted(self))
        return stream
    }

    func stop() {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        if let c { owner.finderStopped(self); c.finish() }
    }

    func deliver(_ list: [LiveSourceInfo]) {
        lock.lock(); let c = continuation; lock.unlock()
        c?.yield(list)
    }
}

final class FakeLiveReceiver: LiveSourceReceiver, @unchecked Sendable {
    let sourceName: String
    private let owner: FakeLiveSources
    private let frames = LiveFrameBox()
    private let lock = NSLock()
    private var state: LiveSourceState = .connecting
    private var closed = false
    private var number: UInt64 = 0
    private var onState: (@Sendable (LiveSourceState) -> Void)?
    private let sleepGate = DispatchSemaphore(value: 0)
    private let stallGate = DispatchSemaphore(value: 0)

    init(owner: FakeLiveSources, sourceName: String) {
        self.owner = owner
        self.sourceName = sourceName
    }

    func startThread() {
        let thread = Thread { [self] in run() }
        thread.name = "WorshipFlow.fakeLiveSource"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func run() {
        let period = 1.0 / owner.frameRate
        while !isClosed {
            if owner.status(of: sourceName).stalled {
                stallGate.wait()                      // blocked here until the stall ends or the receiver closes; nothing else waits on this thread
                continue
            }
            produce()
            _ = sleepGate.wait(timeout: .now() + period)
        }
    }

    private var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    func wake() { stallGate.signal() }

    /// One step of the source: a frame when the source is on the network and not stalled, the end of "receiving" when it is not.
    func produce() {
        guard !isClosed else { return }
        let status = owner.status(of: sourceName)
        guard status.present else { sourceChanged(); return }
        guard !status.stalled else { return }
        lock.lock(); number += 1; let n = number; lock.unlock()
        guard let buffer = Self.makeBuffer(width: owner.width, height: owner.height, number: n) else { return }
        frames.store(buffer, frameRate: owner.frameRate)
        setState(.receiving)
    }

    /// The source was dropped: a receiver that was receiving is now lost, with the time.
    func sourceChanged() {
        guard !owner.status(of: sourceName).present else { return }
        lock.lock(); let current = state; lock.unlock()
        if current == .receiving { setState(.lost(since: owner.clock())) }
    }

    private func setState(_ new: LiveSourceState) {
        lock.lock()
        guard !closed, state != new else { lock.unlock(); return }
        state = new
        let handler = onState
        lock.unlock()
        handler?(new)
    }

    func snapshot() -> LiveSourceSnapshot {
        let c = frames.counters()
        lock.lock(); defer { lock.unlock() }
        return LiveSourceSnapshot(state: state, width: c.width, height: c.height, frameRate: c.frameRate,
                                  framesReceived: c.received, framesReplacedBeforeShown: c.replacedBeforeShown, isClosed: closed)
    }

    func latestPixelBuffer() -> CVPixelBuffer? { frames.take() }

    func setOnStateChange(_ handler: (@Sendable (LiveSourceState) -> Void)?) {
        lock.lock(); onState = handler; lock.unlock()
    }

    func close() {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        closed = true
        onState = nil
        lock.unlock()
        sleepGate.signal()
        stallGate.signal()
        owner.receiverClosed(self)
    }

    private static func makeBuffer(width: Int, height: Int, number: UInt64) -> CVPixelBuffer? {
        let attributes: [String: Any] = [kCVPixelBufferMetalCompatibilityKey as String: true,
                                         kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        var created: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &created) == kCVReturnSuccess,
              let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        memset(base, 0x80, CVPixelBufferGetBytesPerRow(buffer) * height)
        base.storeBytes(of: number, as: UInt64.self)
        return buffer
    }
}
