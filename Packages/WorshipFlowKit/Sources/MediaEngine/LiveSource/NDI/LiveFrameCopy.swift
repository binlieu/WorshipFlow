// MEDIA-004b: the one copy of a live frame. NDI delivers straight (not premultiplied) BGRA, or BGRX with the fourth byte at 255; the compositor
// expects premultiplied alpha, so a frame with alpha is premultiplied during the copy and an opaque frame is copied as it is. Pure: no framework,
// no library, so it is unit tested with plain arrays.
import Foundation

/// How the alpha of a frame is to be treated while it is copied.
public enum LiveFrameAlpha: Sendable, Equatable {
    /// BGRX: the picture has no alpha; copy the bytes as they are.
    case opaque
    /// BGRA with straight alpha: multiply each colour by alpha while copying.
    case straight
}

public enum LiveFrameCopy {
    /// `colour * alpha / 255`, rounded to the nearest whole number (halves go up). 0 for alpha 0; the colour itself for alpha 255.
    @inline(__always)
    public static func premultiply(_ colour: UInt8, alpha: UInt8) -> UInt8 {
        UInt8((UInt32(colour) * UInt32(alpha) + 127) / 255)
    }

    /// Copies `height` rows of `width` BGRA pixels. Each stride is the byte distance from one row to the next, at least `width * 4`; bytes between
    /// the end of a row's pixels and the next row (padding) are neither read from the source into the picture nor written in the destination.
    /// A width or height of 0 or less copies nothing.
    public static func copy(from source: UnsafeRawPointer, sourceStride: Int, to destination: UnsafeMutableRawPointer, destinationStride: Int,
                            width: Int, height: Int, alpha: LiveFrameAlpha) {
        guard width > 0, height > 0, sourceStride >= width * 4, destinationStride >= width * 4 else { return }
        let rowBytes = width * 4
        switch alpha {
        case .opaque:
            for y in 0..<height {
                memcpy(destination + y * destinationStride, source + y * sourceStride, rowBytes)
            }
        case .straight:
            for y in 0..<height {
                let s = (source + y * sourceStride).assumingMemoryBound(to: UInt8.self)
                let d = (destination + y * destinationStride).assumingMemoryBound(to: UInt8.self)
                var x = 0
                while x < rowBytes {
                    let a = s[x + 3]
                    if a == 255 {
                        d[x] = s[x]; d[x + 1] = s[x + 1]; d[x + 2] = s[x + 2]; d[x + 3] = 255
                    } else if a == 0 {
                        d[x] = 0; d[x + 1] = 0; d[x + 2] = 0; d[x + 3] = 0
                    } else {
                        d[x] = premultiply(s[x], alpha: a)
                        d[x + 1] = premultiply(s[x + 1], alpha: a)
                        d[x + 2] = premultiply(s[x + 2], alpha: a)
                        d[x + 3] = a
                    }
                    x += 4
                }
            }
        }
    }
}
