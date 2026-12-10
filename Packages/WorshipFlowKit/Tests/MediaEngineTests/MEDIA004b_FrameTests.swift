// MEDIA-004b (MEDIA): the pure parts of the NDI bridge, none of which needs the NDI library: the one copy of a frame (stride, odd widths,
// premultiplying alpha), the pool of pixel buffers, and the rule that turns "frames arrived / connections / silence" into connecting, receiving, lost.
import Testing
import Foundation
import CoreVideo
import Domain
@testable import MediaEngine

@Suite struct MEDIA004b_FrameCopyTests {
    /// A source of `width` x `height` BGRA pixels in rows of `stride` bytes; every pixel is `pixel`, every padding byte is 0xEE.
    private func source(width: Int, height: Int, stride: Int, pixel: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0xEE, count: stride * height)
        for y in 0..<height { for x in 0..<width { for c in 0..<4 { bytes[y * stride + x * 4 + c] = pixel[c] } } }
        return bytes
    }

    private func run(width: Int, height: Int, sourceStride: Int, destinationStride: Int, pixel: [UInt8], alpha: LiveFrameAlpha) -> [UInt8] {
        let src = source(width: width, height: height, stride: sourceStride, pixel: pixel)
        var dst = [UInt8](repeating: 0x55, count: destinationStride * height)
        src.withUnsafeBytes { s in
            dst.withUnsafeMutableBytes { d in
                LiveFrameCopy.copy(from: s.baseAddress!, sourceStride: sourceStride, to: d.baseAddress!, destinationStride: destinationStride,
                                   width: width, height: height, alpha: alpha)
            }
        }
        return dst
    }

    @Test func anOpaqueFrameIsCopiedByteForByteAndNotTouched() {
        // alpha bytes are 255 in a BGRX frame; even if they were not, an opaque frame is not changed
        let out = run(width: 3, height: 2, sourceStride: 12, destinationStride: 12, pixel: [10, 20, 30, 7], alpha: .opaque)
        for y in 0..<2 { for x in 0..<3 { #expect(Array(out[y * 12 + x * 4 ..< y * 12 + x * 4 + 4]) == [10, 20, 30, 7]) } }
    }

    @Test(arguments: [(1, 1), (3, 2), (5, 3), (7, 1), (1, 5), (1919, 2)])
    func oddWidthsAndHeightsAreCopiedWhole(_ size: (Int, Int)) {
        let (w, h) = size
        let out = run(width: w, height: h, sourceStride: w * 4, destinationStride: w * 4, pixel: [1, 2, 3, 4], alpha: .opaque)
        for y in 0..<h { for x in 0..<w { #expect(Array(out[y * w * 4 + x * 4 ..< y * w * 4 + x * 4 + 4]) == [1, 2, 3, 4]) } }
    }

    @Test func aSourceStrideLargerThanTheWidthSkipsThePaddingAndADestinationStrideLargerLeavesItAlone() {
        let w = 3, h = 3
        let out = run(width: w, height: h, sourceStride: 20, destinationStride: 32, pixel: [9, 8, 7, 255], alpha: .straight)
        for y in 0..<h {
            for x in 0..<w { #expect(Array(out[y * 32 + x * 4 ..< y * 32 + x * 4 + 4]) == [9, 8, 7, 255]) }
            // the 20 padding bytes of the source (0xEE) were never read into the picture, the destination's padding is as it was (0x55)
            for p in (w * 4)..<32 { #expect(out[y * 32 + p] == 0x55) }
        }
    }

    @Test func alphaZeroMakesTheColourZero() {
        let out = run(width: 2, height: 1, sourceStride: 8, destinationStride: 8, pixel: [200, 100, 50, 0], alpha: .straight)
        #expect(Array(out[0..<4]) == [0, 0, 0, 0] && Array(out[4..<8]) == [0, 0, 0, 0])
    }

    @Test func alphaFullLeavesTheColourAlone() {
        let out = run(width: 2, height: 1, sourceStride: 8, destinationStride: 8, pixel: [200, 100, 50, 255], alpha: .straight)
        #expect(Array(out[0..<4]) == [200, 100, 50, 255])
    }

    @Test func alpha128HalvesTheColourRoundedToNearest() {
        // (c * 128 + 127) / 255: 255 -> 128, 200 -> 100, 100 -> 50, 1 -> 1 (0.5 rounds up), 0 -> 0
        let out = run(width: 5, height: 1, sourceStride: 20, destinationStride: 20, pixel: [255, 200, 100, 128], alpha: .straight)
        #expect(Array(out[0..<4]) == [128, 100, 50, 128])
        #expect(LiveFrameCopy.premultiply(1, alpha: 128) == 1)
        #expect(LiveFrameCopy.premultiply(0, alpha: 128) == 0)
    }

    @Test func premultiplyNeverExceedsTheAlphaForAnyColourAndAlpha() {
        for a in 0...255 { for c in 0...255 {
            let p = LiveFrameCopy.premultiply(UInt8(c), alpha: UInt8(a))
            let within = Int(p) <= a
            let fullKeeps = a != 255 || Int(p) == c
            let zeroClears = a != 0 || p == 0
            #expect(within && fullKeeps && zeroClears)
        } }
    }

    @Test func aFrameWithAlphaIsPremultipliedPerPixelInOneCopy() {
        var src = [UInt8](repeating: 0, count: 8)
        src.replaceSubrange(0..<4, with: [100, 200, 40, 128])      // b g r a
        src.replaceSubrange(4..<8, with: [100, 200, 40, 0])
        var dst = [UInt8](repeating: 0x55, count: 8)
        src.withUnsafeBytes { s in dst.withUnsafeMutableBytes { d in
            LiveFrameCopy.copy(from: s.baseAddress!, sourceStride: 8, to: d.baseAddress!, destinationStride: 8, width: 2, height: 1, alpha: .straight)
        } }
        #expect(dst == [50, 100, 20, 128, 0, 0, 0, 0])
    }

    @Test func aDegenerateSizeCopiesNothing() {
        var dst = [UInt8](repeating: 0x55, count: 8)
        let src = [UInt8](repeating: 1, count: 8)
        src.withUnsafeBytes { s in dst.withUnsafeMutableBytes { d in
            LiveFrameCopy.copy(from: s.baseAddress!, sourceStride: 8, to: d.baseAddress!, destinationStride: 8, width: 0, height: 5, alpha: .straight)
            LiveFrameCopy.copy(from: s.baseAddress!, sourceStride: 8, to: d.baseAddress!, destinationStride: 8, width: 2, height: 0, alpha: .opaque)
        } }
        #expect(dst == [UInt8](repeating: 0x55, count: 8))
    }
}

@Suite struct MEDIA004b_FramePoolTests {
    @Test func buffersAreBGRAIOSurfaceBackedAndMetalCompatible() throws {
        let pool = LiveFramePool()
        let buffer = try #require(pool.makeBuffer(width: 64, height: 36))
        #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA)
        #expect(CVPixelBufferGetIOSurface(buffer) != nil)
        #expect(CVPixelBufferGetWidth(buffer) == 64 && CVPixelBufferGetHeight(buffer) == 36)
    }

    @Test func onceWarmNothingNewIsAllocatedPerFrame() throws {
        let pool = LiveFramePool()
        var surfaces = Set<IOSurfaceID>()
        for _ in 0..<60 {
            let buffer = try #require(pool.makeBuffer(width: 128, height: 72))
            surfaces.insert(IOSurfaceGetID(try #require(CVPixelBufferGetIOSurface(buffer)).takeUnretainedValue()))
        }                                                       // each buffer is released before the next is asked for
        #expect(surfaces.count <= 3)
        #expect(pool.poolsCreated == 1)
    }

    @Test func aSizeChangeMakesANewPoolAndTheSameSizeDoesNot() throws {
        let pool = LiveFramePool()
        _ = pool.makeBuffer(width: 64, height: 36)
        _ = pool.makeBuffer(width: 64, height: 36)
        #expect(pool.poolsCreated == 1)
        let bigger = try #require(pool.makeBuffer(width: 128, height: 72))
        #expect(pool.poolsCreated == 2 && CVPixelBufferGetWidth(bigger) == 128)
        _ = pool.makeBuffer(width: 64, height: 36)
        #expect(pool.poolsCreated == 3)
    }

    @Test func memoryIsBoundedAFrameThatCannotBeAllocatedIsDroppedNotQueued() throws {
        let pool = LiveFramePool(allocationLimit: 4)
        var held: [CVPixelBuffer] = []
        for _ in 0..<4 { held.append(try #require(pool.makeBuffer(width: 32, height: 32))) }
        #expect(pool.makeBuffer(width: 32, height: 32) == nil)
        #expect(pool.refusedCount == 1)
        held.removeFirst()                                      // a consumer lets one go: the pool serves again
        #expect(pool.makeBuffer(width: 32, height: 32) != nil)
    }

    @Test func sizesThatCannotBeBuffersAreRefused() {
        let pool = LiveFramePool()
        #expect(pool.makeBuffer(width: 0, height: 10) == nil)
        #expect(pool.makeBuffer(width: 10, height: -1) == nil)
        #expect(pool.makeBuffer(width: 1_000_000, height: 1_000_000) == nil)
    }
}

@Suite struct MEDIA004b_StateRuleTests {
    @Test func aReceiverStartsConnectingAndStaysSoWithoutFrames() {
        var rule = LiveStateRule()
        #expect(rule.state == .connecting)
        #expect(rule.observe(connections: 0, at: 10) == nil)
        #expect(rule.observe(connections: 1, at: 500) == nil)       // a source never seen is "not found" by the operator text, not "lost"
        #expect(rule.state == .connecting)
    }

    @Test func theFirstFrameMeansReceivingAndANewFrameChangesNothing() {
        var rule = LiveStateRule()
        #expect(rule.frameArrived(at: 1) == .receiving)
        #expect(rule.frameArrived(at: 1.03) == nil)
        #expect(rule.state == .receiving)
    }

    @Test func connectionsDroppingToZeroAfterFramesMeansLostSinceTheLastFrame() {
        var rule = LiveStateRule()
        _ = rule.frameArrived(at: 100)
        #expect(rule.observe(connections: 1, at: 100.2) == nil)
        #expect(rule.observe(connections: 0, at: 103) == .lost(since: 100))
        #expect(rule.observe(connections: 0, at: 104) == nil)       // reported once
    }

    @Test func silenceWhileStillConnectedMeansLostOnlyAfterTheLimit() {
        var rule = LiveStateRule()
        _ = rule.frameArrived(at: 50)
        #expect(rule.observe(connections: 1, at: 50 + LiveStateRule.silenceLimit - 0.1) == nil)
        #expect(rule.observe(connections: 1, at: 50 + LiveStateRule.silenceLimit) == .lost(since: 50))
    }

    @Test func aLostSourceThatSendsAgainIsReceivingAgain() {
        var rule = LiveStateRule()
        _ = rule.frameArrived(at: 1)
        _ = rule.observe(connections: 0, at: 2)
        #expect(rule.state == .lost(since: 1))
        #expect(rule.frameArrived(at: 9) == .receiving)
    }

    @Test func theLimitIsStated() {
        #expect(LiveStateRule.silenceLimit == 5)
    }
}
