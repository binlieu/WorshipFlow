// MEDIA-004a (MEDIA): the live-source boundary (finder, receiver, availability, fake) and how the registry serves a live item's frames. Counters and a
// hand-stepped fake, not wall-clock, except the tests that name a thread.
import Testing
import Foundation
import CoreVideo
import Domain
@testable import MediaEngine

final class LiveClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = 1000.0
    func now() -> Double { lock.lock(); defer { lock.unlock() }; return t }
    func advance(_ s: Double) { lock.lock(); t += s; lock.unlock() }
}

final class LiveEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [(UUID, LiveSourceStatus?)] = []
    func add(_ id: UUID, _ s: LiveSourceStatus?) { lock.lock(); list.append((id, s)); lock.unlock() }
    var all: [(UUID, LiveSourceStatus?)] { lock.lock(); defer { lock.unlock() }; return list }
}

/// Polls until `check` is true or five seconds pass (threads, not time, are what is waited for).
func waitUntil(_ check: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(5)
    while Date() < end { if check() { return true }; Thread.sleep(forTimeInterval: 0.005) }
    return check()
}

@Suite struct MEDIA004a_LiveSourceTests {
    // MARK: Availability and the not-built implementation

    @Test func theRealImplementationOfThisTaskIsNotBuiltAndOpensNothing() async throws {
        let boundary = NotBuiltLiveSources()
        #expect(boundary.availability == .notBuilt)
        #expect(throws: LiveSourceError.notBuilt) { _ = try boundary.openReceiver(sourceName: "S") }
        let finder = boundary.makeFinder()
        var lists: [[LiveSourceInfo]] = []
        for await list in finder.start() { lists.append(list) }
        #expect(lists == [[]])
    }

    // MARK: Finder

    @Test func theFinderRunsOnlyBetweenStartAndStopAndDeliversChanges() async throws {
        let fake = FakeLiveSources(runsThreads: false)
        fake.setSource("A (One)", address: "10.0.0.5:5961")
        let finder = fake.makeFinder()
        #expect(fake.runningFinderCount == 0 && fake.totalFinderStarts == 0)
        var iterator = finder.start().makeAsyncIterator()
        #expect(fake.runningFinderCount == 1)
        #expect(await iterator.next() == [LiveSourceInfo(name: "A (One)", address: "10.0.0.5:5961")])
        fake.setSource("B (Two)")
        #expect(await iterator.next()?.map(\.name) == ["A (One)", "B (Two)"])
        fake.dropSource("A (One)")
        #expect(await iterator.next()?.map(\.name) == ["B (Two)"])
        finder.stop()
        #expect(fake.runningFinderCount == 0)
        #expect(await iterator.next() == nil)                 // the stream ended
        fake.setSource("C (Three)")                           // nothing is delivered, nothing runs
        #expect(fake.runningFinderCount == 0)
    }

    // MARK: Receiver

    @Test func aReceiverConnectsThenReceivesNumberedBGRAFramesAndCountsThem() throws {
        let fake = FakeLiveSources(frameRate: 25, width: 64, height: 36, runsThreads: false)
        fake.setSource("S")
        let receiver = try fake.openReceiver(sourceName: "S")
        #expect(receiver.snapshot().state == .connecting && receiver.latestPixelBuffer() == nil)
        fake.produceFrame(for: "S")
        let first = try #require(receiver.latestPixelBuffer())
        #expect(CVPixelBufferGetPixelFormatType(first) == kCVPixelFormatType_32BGRA)
        #expect(CVPixelBufferGetWidth(first) == 64 && CVPixelBufferGetHeight(first) == 36)
        #expect(CVPixelBufferGetIOSurface(first) != nil)       // can become a Metal texture
        #expect(FakeLiveSources.frameNumber(of: first) == 1)
        var snap = receiver.snapshot()
        #expect(snap.state == .receiving && snap.framesReceived == 1 && snap.framesReplacedBeforeShown == 0)
        #expect(snap.width == 64 && snap.height == 36 && snap.frameRate == 25)
        // Three frames arrive before anything looks: the newest replaces the others, and two were replaced unseen.
        fake.produceFrame(for: "S"); fake.produceFrame(for: "S"); fake.produceFrame(for: "S")
        snap = receiver.snapshot()
        #expect(snap.framesReceived == 4 && snap.framesReplacedBeforeShown == 2)
        #expect(FakeLiveSources.frameNumber(of: try #require(receiver.latestPixelBuffer())) == 4)
        fake.produceFrame(for: "S")                            // the one before was shown: not counted as replaced
        #expect(receiver.snapshot().framesReplacedBeforeShown == 2)
        receiver.close()
        #expect(receiver.snapshot().isClosed)
        receiver.close()                                       // twice is fine
        #expect(fake.totalReceiversClosed == 1 && fake.openReceiverCount == 0)
    }

    @Test func aDroppedSourceIsLostWithTheTimeHoldsItsLastFrameAndComesBack() throws {
        let clock = LiveClock()
        let fake = FakeLiveSources(runsThreads: false, clock: { clock.now() })
        fake.setSource("S")
        let receiver = try fake.openReceiver(sourceName: "S")
        let seen = NSLock(); nonisolated(unsafe) var states: [LiveSourceState] = []
        receiver.setOnStateChange { seen.lock(); states.append($0); seen.unlock() }
        fake.produceFrame(for: "S"); fake.produceFrame(for: "S"); fake.produceFrame(for: "S")
        clock.advance(7)
        fake.dropSource("S")
        #expect(receiver.snapshot().state == .lost(since: 1007))
        #expect(FakeLiveSources.frameNumber(of: try #require(receiver.latestPixelBuffer())) == 3)       // the last frame is held
        fake.produceFrame(for: "S")                            // still gone: no new frame, still lost
        #expect(receiver.snapshot().state == .lost(since: 1007) && receiver.snapshot().framesReceived == 3)
        fake.setSource("S")
        fake.produceFrame(for: "S")
        #expect(receiver.snapshot().state == .receiving)
        #expect(FakeLiveSources.frameNumber(of: try #require(receiver.latestPixelBuffer())) == 4)
        seen.lock(); #expect(states == [.receiving, .lost(since: 1007), .receiving]); seen.unlock()          // state changes only, never one per frame
        receiver.close()
    }

    @Test func aSourceThatIsNotOnTheNetworkStaysConnectingAndShowsNothing() throws {
        let fake = FakeLiveSources(runsThreads: false)
        let receiver = try fake.openReceiver(sourceName: "Nowhere")
        for _ in 0..<5 { fake.produceFrame(for: "Nowhere") }
        #expect(receiver.snapshot().state == .connecting && receiver.snapshot().framesReceived == 0 && receiver.latestPixelBuffer() == nil)
        receiver.close()
    }

    @Test func theFakeProducesFramesOnItsOwnThreadAndStopsWhenClosed() throws {
        let fake = FakeLiveSources(frameRate: 200)
        fake.setSource("S")
        let receiver = try fake.openReceiver(sourceName: "S")
        #expect(waitUntil { receiver.snapshot().framesReceived >= 5 })
        #expect(receiver.snapshot().state == .receiving)
        receiver.close()
        let frozen = receiver.snapshot().framesReceived
        Thread.sleep(forTimeInterval: 0.05)
        #expect(receiver.snapshot().framesReceived <= frozen + 1)       // at most the frame that was being made when it closed
        #expect(fake.openReceiverCount == 0)
    }

    @Test func aStalledReceiverBlocksNeitherALookupNorClose() throws {
        let fake = FakeLiveSources(frameRate: 200)
        fake.setSource("S")
        let receiver = try fake.openReceiver(sourceName: "S")
        #expect(waitUntil { receiver.snapshot().framesReceived >= 2 })
        fake.setStalled("S", true)
        Thread.sleep(forTimeInterval: 0.05)
        let before = receiver.snapshot().framesReceived
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            for _ in 0..<1000 { _ = receiver.latestPixelBuffer(); _ = receiver.snapshot() }
            receiver.close()
            done.signal()
        }
        #expect(done.wait(timeout: .now() + 5) == .success)
        #expect(receiver.snapshot().framesReceived <= before + 1)       // no frames while stalled
        #expect(receiver.snapshot().state == .receiving)                // a stall is silence, not a drop
        #expect(fake.openReceiverCount == 0)
    }

    // MARK: Registry

    private struct Rig {
        let fake: FakeLiveSources
        let registry: MediaRegistry
        let clock: LiveClock
        let events: LiveEvents
        let id: UUID
        init(runsThreads: Bool = false, source: String = "S", present: Bool = true) {
            clock = LiveClock()
            let clockRef = clock
            fake = FakeLiveSources(runsThreads: runsThreads, clock: { clockRef.now() })
            if present { fake.setSource(source) }
            registry = MediaRegistry(liveSources: fake, liveClock: { clockRef.now() })
            id = UUID()
            registry.register(MediaAsset(id: id, name: "Camera", kind: .live, path: source))
            events = LiveEvents()
            let sink = events
            registry.setOnLiveStatusChange { sink.add($0, $1) }
        }
        func background(_ id: UUID? = nil) -> MediaLayers {
            var layers = MediaLayers()
            layers.setBackground(MediaSelection(assetID: id ?? self.id, kind: .live, duration: nil), at: 0)
            return layers
        }
        func foreground(_ id: UUID? = nil) -> MediaLayers {
            var layers = MediaLayers()
            layers.startForeground(MediaSelection(assetID: id ?? self.id, kind: .live, duration: nil), at: 0)
            return layers
        }
    }

    @Test func nothingIsOpenUntilALiveItemIsUsed() {
        let rig = Rig()
        #expect(rig.fake.openReceiverCount == 0 && rig.fake.totalReceiversOpened == 0 && rig.registry.openLiveReceiverCount == 0)
        rig.registry.apply(MediaLayers())
        #expect(rig.fake.totalReceiversOpened == 0)
        #expect(rig.registry.liveStatus(of: rig.id) == nil)
    }

    @Test func aLiveBackgroundOpensOneReceiverServesItsFramesAndClosesWhenDropped() throws {
        let rig = Rig()
        let media = SceneMedia.live(rig.id)
        rig.registry.apply(rig.background())
        #expect(rig.fake.openReceiverCount == 1)
        #expect(rig.registry.currentPixelBuffer(for: media, layer: .background) == nil)           // no frame yet: nothing is drawn
        rig.fake.produceFrame(for: "S")
        let frame = try #require(rig.registry.currentPixelBuffer(for: media, layer: .background))
        #expect(FakeLiveSources.frameNumber(of: frame) == 1 && CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA)
        #expect(rig.registry.currentPixelBuffer(for: media, layer: .foreground) == nil)           // not the layer that holds it
        #expect(rig.registry.currentPixelBuffer(for: .live(UUID()), layer: .background) == nil)
        #expect(rig.registry.availability(of: rig.id) == .delivering)
        rig.registry.apply(rig.background())                                                      // the same layer again reopens nothing
        #expect(rig.fake.totalReceiversOpened == 1)
        rig.registry.apply(MediaLayers())
        #expect(rig.fake.openReceiverCount == 0 && rig.fake.totalReceiversClosed == 1)
        #expect(rig.registry.currentPixelBuffer(for: media, layer: .background) == nil)
        #expect(rig.registry.availability(of: rig.id) == .notOpen && rig.registry.liveStatus(of: rig.id) == nil)
    }

    @Test func aLiveForegroundIsServedOnTheForegroundLayer() throws {
        let rig = Rig()
        rig.registry.apply(rig.foreground())
        rig.fake.produceFrame(for: "S")
        #expect(rig.registry.currentPixelBuffer(for: .live(rig.id), layer: .foreground) != nil)
        #expect(rig.registry.currentPixelBuffer(for: .live(rig.id), layer: .background) == nil)
    }

    @Test func aBackgroundAForegroundAndAnObjectOfOneSourceShareOneReceiver() throws {
        let rig = Rig()
        var both = rig.background()
        both.startForeground(MediaSelection(assetID: rig.id, kind: .live, duration: nil), at: 0)
        rig.registry.apply(both)
        rig.registry.applyLiveObjects([rig.id])
        rig.registry.setLivePreview(rig.id)
        #expect(rig.fake.totalReceiversOpened == 1 && rig.registry.openLiveReceiverCount == 1)
        rig.fake.produceFrame(for: "S")
        #expect(rig.registry.currentObjectPixelBuffer(for: rig.id) != nil)
        #expect(rig.registry.livePixelBuffer(for: rig.id) != nil)
        // Let go of the uses one by one: the receiver stays until the last.
        rig.registry.setLivePreview(nil)
        rig.registry.applyLiveObjects([])
        rig.registry.apply(rig.background())          // the foreground ends
        #expect(rig.fake.openReceiverCount == 1)
        #expect(rig.registry.currentObjectPixelBuffer(for: rig.id) == nil)
        rig.registry.apply(MediaLayers())
        #expect(rig.fake.openReceiverCount == 0 && rig.fake.totalReceiversClosed == 1)
    }

    @Test func twoItemsNamingOneSourceShareOneReceiver() {
        let rig = Rig()
        let other = UUID()
        rig.registry.register(MediaAsset(id: other, name: "Camera again", kind: .live, path: "S"))
        rig.registry.apply(rig.background())
        rig.registry.applyLiveObjects([other])
        #expect(rig.fake.totalReceiversOpened == 1)
        rig.registry.closeAll()
        #expect(rig.fake.openReceiverCount == 0 && rig.fake.totalReceiversClosed == 1)
    }

    @Test func aLostSourceKeepsItsLastFrameOnTheLayerAndTheOperatorIsTold() throws {
        let rig = Rig()
        rig.registry.apply(rig.background())
        rig.fake.produceFrame(for: "S"); rig.fake.produceFrame(for: "S")
        rig.clock.advance(3)
        rig.fake.dropSource("S")
        let status = try #require(rig.registry.liveStatus(of: rig.id))
        #expect(status.state == .lost(since: 1003) && status.hasReceived)
        rig.clock.advance(12)
        #expect(status.operatorText(at: rig.clock.now())?.contains("12 s ago") == true)
        // The screens are not blanked: the layer is still there and still gives the last frame. It is not reported as failed or stalled.
        #expect(FakeLiveSources.frameNumber(of: try #require(rig.registry.currentPixelBuffer(for: .live(rig.id), layer: .background))) == 2)
        #expect(rig.registry.availability(of: rig.id) == .delivering)
        #expect(!rig.registry.unavailableAssetIDs.contains(rig.id))
        // It comes back by itself.
        rig.fake.setSource("S")
        rig.fake.produceFrame(for: "S")
        #expect(rig.registry.liveStatus(of: rig.id)?.state == .receiving)
        #expect(FakeLiveSources.frameNumber(of: try #require(rig.registry.currentPixelBuffer(for: .live(rig.id), layer: .background))) == 3)
        // The handler heard: opened (connecting), receiving, lost, receiving, and nothing for the frames in between.
        let states = rig.events.all.compactMap { $0.1?.state }
        #expect(states == [.connecting, .receiving, .lost(since: 1003), .receiving])
    }

    @Test func aSourceNeverFoundShowsNothingAndTheOperatorIsToldAfterAWhile() throws {
        let rig = Rig(source: "Nowhere", present: false)
        rig.registry.apply(rig.background())
        for _ in 0..<3 { rig.fake.produceFrame(for: "Nowhere") }
        #expect(rig.registry.currentPixelBuffer(for: .live(rig.id), layer: .background) == nil)
        let status = try #require(rig.registry.liveStatus(of: rig.id))
        #expect(status.state == .connecting && !status.hasReceived)
        #expect(status.operatorText(at: rig.clock.now()) == nil)
        rig.clock.advance(LiveSourceStatus.notFoundAfter)
        #expect(status.operatorText(at: rig.clock.now())?.contains("Source not found") == true)
        #expect(rig.registry.availability(of: rig.id) == .starting)
    }

    @Test func aBuildThatCannotConnectKeepsTheUseSoTheOperatorSeesWhyAndDrawsNothing() throws {
        let clock = LiveClock()
        let registry = MediaRegistry(liveClock: { clock.now() })          // the default boundary: not built
        let id = UUID()
        registry.register(MediaAsset(id: id, name: "Camera", kind: .live, path: "S"))
        var layers = MediaLayers()
        layers.setBackground(MediaSelection(assetID: id, kind: .live, duration: nil), at: 0)
        registry.apply(layers)
        #expect(registry.openLiveReceiverCount == 0)
        #expect(registry.currentPixelBuffer(for: .live(id), layer: .background) == nil)
        #expect(registry.liveStatus(of: id)?.state == .connecting)
        registry.apply(MediaLayers())
        #expect(registry.liveStatus(of: id) == nil)
    }

    @Test func removingAnItemFromTheBinClosesItsReceiver() {
        let rig = Rig()
        rig.registry.apply(rig.background())
        rig.registry.applyLiveObjects([rig.id])
        rig.registry.unregister(rig.id)
        #expect(rig.fake.openReceiverCount == 0)
        #expect(rig.registry.currentObjectPixelBuffer(for: rig.id) == nil)
    }

    @Test func aStalledSourceNeverBlocksClosingEverythingNorALookup() throws {
        let rig = Rig(runsThreads: true)
        rig.registry.apply(rig.background())
        rig.registry.applyLiveObjects([rig.id])
        #expect(waitUntil { rig.registry.currentPixelBuffer(for: .live(rig.id), layer: .background) != nil })
        rig.fake.setStalled("S", true)
        Thread.sleep(forTimeInterval: 0.03)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            for _ in 0..<2000 { _ = rig.registry.currentPixelBuffer(for: .live(rig.id), layer: .background); _ = rig.registry.currentObjectPixelBuffer(for: rig.id) }
            rig.registry.closeAll()
            done.signal()
        }
        #expect(done.wait(timeout: .now() + 5) == .success)
        #expect(rig.fake.openReceiverCount == 0)
    }
}
