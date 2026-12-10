// MEDIA-004b: the pool the capture thread copies each live frame into. IOSurface-backed, Metal-compatible 32BGRA buffers from a CVPixelBufferPool:
// once the pool is warm a new frame reuses a buffer a consumer has let go of, so nothing is allocated per frame. A size change makes a new pool.
// Memory is bounded: when `allocationLimit` buffers are out (held by the box, the renderer and the one being filled) a further frame is refused and
// the caller drops it; nothing queues.
import Foundation
import CoreVideo

public final class LiveFramePool: @unchecked Sendable {
    /// More buffers than this out at once make `makeBuffer` return nil (the newest frame in the box, one on screen, one being filled, and some slack).
    public static let defaultAllocationLimit = 8

    private let allocationLimit: Int
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0
    private let lock = NSLock()
    private var created = 0
    private var refused = 0

    public init(allocationLimit: Int = LiveFramePool.defaultAllocationLimit) { self.allocationLimit = max(2, allocationLimit) }

    /// How many pools were made (a pool per size; a steady source makes one).
    public var poolsCreated: Int { lock.lock(); defer { lock.unlock() }; return created }
    /// How many times a buffer was refused because the limit was reached or the allocation failed.
    public var refusedCount: Int { lock.lock(); defer { lock.unlock() }; return refused }

    /// A buffer of the size, or nil when the size is not a picture, the limit is reached or the system cannot allocate. Called from one thread.
    public func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        guard width > 0, height > 0, width <= 16_384, height <= 16_384 else { return nil }
        lock.lock()
        if pool == nil || poolWidth != width || poolHeight != height {
            pool = Self.makePool(width: width, height: height)
            poolWidth = width
            poolHeight = height
            if pool != nil { created += 1 }
        }
        let current = pool
        lock.unlock()
        guard let current else { noteRefusal(); return nil }
        let aux: [String: Any] = [kCVPixelBufferPoolAllocationThresholdKey as String: allocationLimit]
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, current, aux as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer else { noteRefusal(); return nil }
        return buffer
    }

    private func noteRefusal() { lock.lock(); refused += 1; lock.unlock() }

    private static func makePool(width: Int, height: Int) -> CVPixelBufferPool? {
        let poolAttributes: [String: Any] = [kCVPixelBufferPoolMinimumBufferCountKey as String: 3]
        let bufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttributes as CFDictionary, bufferAttributes as CFDictionary, &pool) == kCVReturnSuccess else { return nil }
        return pool
    }
}
