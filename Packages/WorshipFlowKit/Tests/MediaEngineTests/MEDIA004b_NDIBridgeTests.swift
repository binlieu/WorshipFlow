// MEDIA-004b (MEDIA): the real NDI boundary (finder, receiver, loading) running on a FAKE NDI runtime behind the same bridge. The bridge code, the
// threads, the copy and the state rule are the ones that run with the real library; only the function table underneath is the fake. No NDI library,
// no network. One serialized suite: the fake runtime is process-wide.
import Testing
import Foundation
import CoreVideo
import Domain
import NDIC
@testable import MediaEngine

@Suite(.serialized) final class MEDIA004b_NDIBridgeTests {
    /// Every receiver a test opened: closed and waited for at the end so a thread of one test never takes the frames of the next.
    private let opened = OpenedReceivers()

    init() { NDIBFakeInstall() }
    deinit {
        opened.all.forEach { $0.close() }
        NDIBFakeSetStall("S (a)", false)
        _ = waitUntil { opened.all.allSatisfy(\.threadHasEnded) }
        NDIBFakeUninstall()
    }

    /// The fake runtime is installed for the whole test (see `init`); kept as a wrapper so each test reads as "with the fake".
    private func withFake<T>(_ body: () throws -> T) rethrows -> T { try body() }

    /// What `NDIBProbePaths` says for these paths, in order.
    private func probe(_ paths: [String]) -> NDIBLoadStatus {
        let c = paths.map { strdup($0) }
        defer { c.forEach { free($0) } }
        let pointers: [UnsafePointer<CChar>?] = c.map { $0.map { UnsafePointer($0) } }
        return pointers.withUnsafeBufferPointer { NDIBProbePaths($0.baseAddress, Int32($0.count)) }
    }

    /// `width` x `height` pixels of `pixel` in rows of `stride` bytes, padding 0xEE.
    private func bytes(_ width: Int, _ height: Int, stride: Int? = nil, pixel: [UInt8]) -> [UInt8] {
        let s = stride ?? width * 4
        var b = [UInt8](repeating: 0xEE, count: s * height)
        for y in 0..<height { for x in 0..<width { for c in 0..<4 { b[y * s + x * 4 + c] = pixel[c] } } }
        return b
    }

    private func push(_ name: String, _ w: Int, _ h: Int, stride: Int? = nil, kind: NDIBPixelKind = NDIBPixelKindBGRA, pixel: [UInt8],
                      rate: (Int32, Int32) = (30000, 1001), field: NDIBFieldKind = NDIBFieldKindProgressive) {
        let data = bytes(w, h, stride: stride, pixel: pixel)
        data.withUnsafeBufferPointer {
            NDIBFakePushVideo(name, Int32(w), Int32(h), Int32(stride ?? w * 4), kind, $0.baseAddress, rate.0, rate.1, field)
        }
    }

    private func pixel(_ buffer: CVPixelBuffer, _ x: Int, _ y: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        return (0..<4).map { base[y * row + x * 4 + $0] }
    }

    private func receiver(_ name: String, clock: LiveClock = LiveClock()) throws -> NDILiveReceiver {
        let boundary = NDILiveSources(clock: { clock.now() })
        let r = try #require(try boundary.openReceiver(sourceName: name) as? NDILiveReceiver)
        opened.add(r)
        return r
    }

    // MARK: Loading the runtime

    @Test func theFakeRuntimeLoadsAndIsAvailable() {
        withFake {
            #expect(NDIBRuntimeStatus() == NDIBLoadStatusOK)
            #expect(NDILiveSources().availability == .available)
            #expect(String(cString: NDIBRuntimeVersion()).contains("6."))
        }
    }

    @Test func aMissingLibraryIsRuntimeMissingWithTheDownloadLinksAndNothingCrashes() {
        let status = probe(["/nonexistent/one/libndi.dylib", "/nonexistent/two/libndi.dylib"])
        #expect(status == NDIBLoadStatusMissing)
        guard case .runtimeMissing(let text) = NDILiveSources.availability(for: status) else { Issue.record("expected runtimeMissing"); return }
        #expect(text.contains("http://ndi.link/NDIRedistV6Apple") && text.contains("https://ndi.video/tools/"))
        #expect(text.contains("NDI®"))
        #expect(NDIBProbePaths(nil, 0) == NDIBLoadStatusMissing)
    }

    @Test func aFileThatIsNotALibraryIsUnreadableNotACrash() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-library-\(UUID().uuidString).dylib")
        try Data("this is not a library".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let status = probe([file.path])
        #expect(status == NDIBLoadStatusUnreadable)
        guard case .runtimeMissing(let text) = NDILiveSources.availability(for: status) else { Issue.record("expected runtimeMissing"); return }
        #expect(text.contains("could not be loaded"))
    }

    @Test func aLibraryThatIsNotNDI6IsTooOldNotACrash() {
        // a system library that loads but has no NDIlib_v6_load
        let status = probe(["/usr/lib/libSystem.B.dylib"])
        #expect(status == NDIBLoadStatusTooOld)
        guard case .runtimeMissing(let text) = NDILiveSources.availability(for: status) else { Issue.record("expected runtimeMissing"); return }
        #expect(text.contains("older"))
    }

    @Test func theMoreTellingFailureWinsOverAnEarlierMissingOrUnreadableOne() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-library-\(UUID().uuidString).dylib")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(probe(["/nonexistent/libndi.dylib", file.path, "/usr/lib/libSystem.B.dylib"]) == NDIBLoadStatusTooOld)
        #expect(probe(["/nonexistent/libndi.dylib", file.path]) == NDIBLoadStatusUnreadable)
    }

    @Test func everyFailureStatusGivesRuntimeMissingText() {
        for status in [NDIBLoadStatusMissing, NDIBLoadStatusUnreadable, NDIBLoadStatusTooOld, NDIBLoadStatusUnsupportedCPU] {
            guard case .runtimeMissing(let text) = NDILiveSources.availability(for: status) else { Issue.record("expected runtimeMissing"); continue }
            #expect(text.contains("ndi.link") && text.contains("ndi.video/tools"))
        }
        #expect(NDILiveSources.availability(for: NDIBLoadStatusOK) == .available)
    }

    @Test func withoutTheRuntimeNothingOpensAndTheFinderYieldsNothingAndEnds() async throws {
        let boundary = NDILiveSources(clock: { 0 }, runtimeStatus: { NDIBLoadStatusMissing })
        #expect(throws: (any Error).self) { _ = try boundary.openReceiver(sourceName: "S") }
        do { _ = try boundary.openReceiver(sourceName: "S") } catch let error as LiveSourceError {
            if case .runtimeMissing(let text) = error { #expect(text.contains("ndi.video/tools")) } else { Issue.record("wrong error \(error)") }
        }
        var lists: [[LiveSourceInfo]] = []
        for await list in boundary.makeFinder().start() { lists.append(list) }
        #expect(lists == [[]])
        #expect(NDIBFakeCount(NDIBFakeCounterFindersCreated) == 0 && NDIBFakeCount(NDIBFakeCounterReceiversCreated) == 0)
    }

    @Test func theLibraryIsNotStartedByLoadingItOnlyByTheFirstFinderOrReceiver() throws {
        withFake {
            _ = NDIBRuntimeStatus()
            _ = NDILiveSources().availability
            #expect(NDIBFakeCount(NDIBFakeCounterInitializeCalls) == 0)
        }
    }

    // MARK: Receiver

    @Test func theReceiverIsNamedWorshipFlowAsksForTheHighestBandwidthBGRXAndWholeFrames() throws {
        try withFake {
            let r = try receiver("STUDIO (Camera 1)")
            defer { r.close() }
            #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterReceiversCreated) == 1 })
            #expect(String(cString: NDIBFakeLastReceiverSource()) == "STUDIO (Camera 1)")
            #expect(String(cString: NDIBFakeLastReceiverName()) == "WorshipFlow")
            #expect(NDIBFakeLastReceiverBandwidth() == 100)          // NDIlib_recv_bandwidth_highest
            #expect(NDIBFakeLastReceiverColorFormat() == 0)          // NDIlib_recv_color_format_BGRX_BGRA
            #expect(!NDIBFakeLastReceiverAllowedFields())
        }
    }

    @Test func aSourceThatIsNotThereLeavesTheReceiverConnecting() throws {
        try withFake {
            let r = try receiver("NOWHERE (x)")
            defer { r.close() }
            #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterCaptureCalls) > 2 })
            #expect(r.snapshot().state == .connecting && r.latestPixelBuffer() == nil && !r.snapshot().hasReceived)
        }
    }

    @Test func aFrameBecomesTheNewestBufferAndTheStateIsReceiving() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            let states = StateLog()
            r.setOnStateChange { states.add($0) }
            push("S (a)", 8, 4, pixel: [10, 20, 30, 255], rate: (60000, 1001))
            #expect(waitUntil { r.snapshot().framesReceived == 1 })
            let buffer = try #require(r.latestPixelBuffer())
            #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA && CVPixelBufferGetIOSurface(buffer) != nil)
            #expect(CVPixelBufferGetWidth(buffer) == 8 && CVPixelBufferGetHeight(buffer) == 4)
            #expect(pixel(buffer, 7, 3) == [10, 20, 30, 255])
            let snap = r.snapshot()
            #expect(snap.state == .receiving && snap.width == 8 && snap.height == 4 && abs((snap.frameRate ?? 0) - 59.94) < 0.01)
            #expect(waitUntil { states.all == [.receiving] })
            // the library's frame was given back at once
            #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterVideoFreed) == NDIBFakeCount(NDIBFakeCounterVideoDelivered) })
        }
    }

    @Test func aFrameWithAlphaIsPremultipliedAndAnOpaqueFrameIsNot() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            push("S (a)", 2, 2, pixel: [100, 200, 40, 128])
            #expect(waitUntil { r.snapshot().framesReceived == 1 })
            #expect(pixel(try #require(r.latestPixelBuffer()), 1, 1) == [50, 100, 20, 128])
            push("S (a)", 2, 2, kind: NDIBPixelKindBGRX, pixel: [100, 200, 40, 255])
            #expect(waitUntil { r.snapshot().framesReceived == 2 })
            #expect(pixel(try #require(r.latestPixelBuffer()), 0, 0) == [100, 200, 40, 255])
            push("S (a)", 2, 2, pixel: [100, 200, 40, 0])
            #expect(waitUntil { r.snapshot().framesReceived == 3 })
            #expect(pixel(try #require(r.latestPixelBuffer()), 0, 1) == [0, 0, 0, 0])
        }
    }

    @Test func aLineStrideLargerThanTheWidthIsRespectedAndAnOddWidthIsWhole() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            push("S (a)", 5, 3, stride: 32, kind: NDIBPixelKindBGRX, pixel: [1, 2, 3, 255])
            #expect(waitUntil { r.snapshot().framesReceived == 1 })
            let buffer = try #require(r.latestPixelBuffer())
            #expect(CVPixelBufferGetWidth(buffer) == 5 && CVPixelBufferGetHeight(buffer) == 3)
            for y in 0..<3 { for x in 0..<5 { #expect(pixel(buffer, x, y) == [1, 2, 3, 255]) } }
        }
    }

    @Test func aNewerFrameReplacesAnOlderOneAndNothingQueues() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            for i in 0..<20 { push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [UInt8(i), 0, 0, 255]) }
            #expect(waitUntil { r.snapshot().framesReceived == 20 })
            #expect(pixel(try #require(r.latestPixelBuffer()), 0, 0)[0] == 19)
            #expect(r.snapshot().framesReplacedBeforeShown >= 1)
        }
    }

    @Test func aSizeChangeIsShownAtTheNewSize() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [1, 1, 1, 255])
            #expect(waitUntil { r.snapshot().framesReceived == 1 })
            push("S (a)", 10, 6, kind: NDIBPixelKindBGRX, pixel: [2, 2, 2, 255])
            #expect(waitUntil { r.snapshot().framesReceived == 2 })
            let buffer = try #require(r.latestPixelBuffer())
            #expect(CVPixelBufferGetWidth(buffer) == 10 && CVPixelBufferGetHeight(buffer) == 6)
        }
    }

    @Test func audioAndMetadataFramesAreFreedAndIgnoredAndCountAsTheConnectionBeingAlive() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            for _ in 0..<3 { NDIBFakePushAudio("S (a)") }
            for _ in 0..<2 { NDIBFakePushMetadata("S (a)") }
            #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterAudioFreed) == 3 && NDIBFakeCount(NDIBFakeCounterMetadataFreed) == 2 })
            #expect(r.snapshot().framesReceived == 0 && r.snapshot().state == .connecting && r.latestPixelBuffer() == nil)
        }
    }

    @Test func aFrameInAFormatThatWasNotAskedForIsNotShownAndIsGivenBack() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            push("S (a)", 4, 4, kind: NDIBPixelKindOther, pixel: [1, 1, 1, 1])
            #expect(waitUntil { r.unshowableFrames == 1 })
            #expect(NDIBFakeCount(NDIBFakeCounterVideoFreed) == NDIBFakeCount(NDIBFakeCounterVideoDelivered))
            #expect(r.snapshot().framesReceived == 0)
            push("S (a)", 0, 0, stride: 4, kind: NDIBPixelKindBGRA, pixel: [1, 1, 1, 1])
            push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [9, 9, 9, 255])
            #expect(waitUntil { r.snapshot().framesReceived == 1 })                     // the good frame after the bad ones still arrives
        }
    }

    @Test func interlacedFramesAreShownAsGivenWithNoDeinterlacing() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            defer { r.close() }
            push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [5, 5, 5, 255], field: NDIBFieldKindInterleaved)
            #expect(waitUntil { r.snapshot().framesReceived == 1 })
            let buffer = try #require(r.latestPixelBuffer())
            #expect(CVPixelBufferGetHeight(buffer) == 4 && pixel(buffer, 0, 0) == [5, 5, 5, 255])
        }
    }

    @Test func aSourceThatStopsIsLostAndKeepsItsLastFrameAndComesBack() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let clock = LiveClock()
            let r = try receiver("S (a)", clock: clock)
            defer { r.close() }
            let states = StateLog()
            r.setOnStateChange { states.add($0) }
            push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [7, 7, 7, 255])
            #expect(waitUntil { r.snapshot().state == .receiving })
            let sentAt = clock.now()
            clock.advance(3)
            NDIBFakeSetSource("S (a)", false)                                           // the sender goes away: no connection
            #expect(waitUntil { r.snapshot().state == .lost(since: sentAt) })
            #expect(pixel(try #require(r.latestPixelBuffer()), 0, 0) == [7, 7, 7, 255])   // the last frame is held
            NDIBFakeSetSource("S (a)", true)
            push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [8, 8, 8, 255])
            #expect(waitUntil { r.snapshot().state == .receiving && r.snapshot().framesReceived == 2 })
            #expect(states.all == [.receiving, .lost(since: sentAt), .receiving])
        }
    }

    @Test func aConnectedSourceThatSendsNothingIsLostAfterTheSilenceLimit() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let clock = LiveClock()
            let r = try receiver("S (a)", clock: clock)
            defer { r.close() }
            push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [7, 7, 7, 255])
            #expect(waitUntil { r.snapshot().state == .receiving })
            let sentAt = clock.now()
            clock.advance(LiveStateRule.silenceLimit - 1)
            Thread.sleep(forTimeInterval: 0.25)
            #expect(r.snapshot().state == .receiving)
            clock.advance(1)
            #expect(waitUntil { r.snapshot().state == .lost(since: sentAt) })
        }
    }

    @Test func closeReturnsAtOnceTheThreadEndsWithinTheCaptureTimeoutAndTheLibraryReceiverIsDestroyed() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterReceiversCreated) == 1 })
            let t0 = Date()
            r.close()
            r.close()                                                                   // twice is fine
            #expect(Date().timeIntervalSince(t0) < 0.05)
            #expect(waitUntil { r.threadHasEnded })
            #expect(Date().timeIntervalSince(t0) < 1.0)
            #expect(NDIBFakeCount(NDIBFakeCounterReceiversDestroyed) == 1)
            #expect(r.snapshot().isClosed)
        }
    }

    @Test func aCaptureThatHangsDoesNotBlockCloseAndTheThreadEndsAfterTheLibraryReturns() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            NDIBFakeSetStall("S (a)", true)
            let r = try receiver("S (a)")
            #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterCaptureCalls) >= 1 })
            let t0 = Date()
            r.close()
            _ = r.snapshot(); _ = r.latestPixelBuffer()
            #expect(Date().timeIntervalSince(t0) < 0.05)                                // nothing waited for the hung call
            #expect(!r.threadHasEnded)
            NDIBFakeSetStall("S (a)", false)
            #expect(waitUntil { r.threadHasEnded })                                     // the thread is released when the library lets go
            #expect(NDIBFakeCount(NDIBFakeCounterReceiversDestroyed) == 1)
        }
    }

    @Test func aClosedReceiverNeverCallsItsHandlerAgain() throws {
        try withFake {
            NDIBFakeSetSource("S (a)", true)
            let r = try receiver("S (a)")
            let states = StateLog()
            r.setOnStateChange { states.add($0) }
            r.close()
            push("S (a)", 4, 4, kind: NDIBPixelKindBGRX, pixel: [7, 7, 7, 255])
            #expect(waitUntil { r.threadHasEnded })
            Thread.sleep(forTimeInterval: 0.05)
            #expect(states.all.isEmpty)
        }
    }

    // MARK: Finder

    @Test func theFinderListsWhatIsOnTheNetworkAndFollowsChangesAndStopsExplicitly() async throws {
        let finder = NDILiveSources().makeFinder() as! NDILiveFinder
        NDIBFakeSetSource("B (Slides)", true)
        NDIBFakeSetSource("A (Camera 1)", true)
        #expect(NDIBFakeCount(NDIBFakeCounterFindersCreated) == 0)                      // not looking until started
        let stream = finder.start()
        let log = ListLog()
        let reader = Task { for await list in stream { log.add(list.map(\.name)) } }
        #expect(waitUntil { log.all.last == ["A (Camera 1)", "B (Slides)"] })           // sorted, deduplicated
        #expect(log.all.first == [] || log.all.first == ["A (Camera 1)", "B (Slides)"])  // the whole current list first
        NDIBFakeSetSource("C (Cam)", true)
        #expect(waitUntil { log.all.last == ["A (Camera 1)", "B (Slides)", "C (Cam)"] })
        NDIBFakeSetSource("A (Camera 1)", false)
        #expect(waitUntil { log.all.last == ["B (Slides)", "C (Cam)"] })
        finder.stop()
        await reader.value                                                              // the stream ends after stop
        #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterFindersDestroyed) == 1 && finder.activeThreadCount == 0 })
        let waits = NDIBFakeCount(NDIBFakeCounterFindWaitCalls)
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(NDIBFakeCount(NDIBFakeCounterFindWaitCalls) == waits)                   // nothing runs after stop
        NDIBFakeUninstall()
    }

    @Test func aFinderCanBeStartedAgainAfterStop() async throws {
        let finder = NDILiveSources().makeFinder() as! NDILiveFinder
        NDIBFakeSetSource("A (x)", true)
        for _ in 0..<2 {
            let stream = finder.start()
            var first: [String]?
            for await list in stream where list.first?.name == "A (x)" { first = list.map(\.name); break }
            #expect(first == ["A (x)"])
            finder.stop()
        }
        #expect(waitUntil { NDIBFakeCount(NDIBFakeCounterFindersDestroyed) == 2 })
        NDIBFakeUninstall()
    }

    @Test func startingTwiceStopsTheFirst() async throws {
        let finder = NDILiveSources().makeFinder() as! NDILiveFinder
        let first = finder.start()
        let second = finder.start()
        var firstEnded = false
        for await _ in first {}
        firstEnded = true
        #expect(firstEnded)
        finder.stop()
        for await _ in second {}
        #expect(waitUntil { finder.activeThreadCount == 0 })
        NDIBFakeUninstall()
    }
}

final class OpenedReceivers: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [NDILiveReceiver] = []
    func add(_ r: NDILiveReceiver) { lock.lock(); list.append(r); lock.unlock() }
    var all: [NDILiveReceiver] { lock.lock(); defer { lock.unlock() }; return list }
}

final class StateLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [LiveSourceState] = []
    func add(_ s: LiveSourceState) { lock.lock(); list.append(s); lock.unlock() }
    var all: [LiveSourceState] { lock.lock(); defer { lock.unlock() }; return list }
}

final class ListLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    func add(_ s: [String]) { lock.lock(); list.append(s); lock.unlock() }
    var all: [[String]] { lock.lock(); defer { lock.unlock() }; return list }
}
