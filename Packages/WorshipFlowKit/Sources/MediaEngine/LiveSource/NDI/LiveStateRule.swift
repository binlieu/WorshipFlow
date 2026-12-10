// MEDIA-004b: when a live source is connecting, receiving or lost, from what the receiver can see: a frame arrived, how many senders it is connected
// to, and how long it has been quiet. Pure: times are seconds on whatever monotonic clock the receiver was given.
//
//  - connecting: opened and no frame yet. It stays so however long it takes (the operator text says "not found" after a while; that is not "lost").
//  - receiving: a frame has arrived.
//  - lost(since:): frames had been arriving and then either the library reports no connection to a sender, or no frame has arrived for
//    `silenceLimit` seconds although it still reports a connection. `since` is the arrival time of the last frame. The next frame makes it receiving.
// Limit: a sender that is connected but legitimately sends no frame for `silenceLimit` seconds is reported lost (the last picture stays on the screens
// and it recovers by itself at its next frame). NDI senders deliver frames continuously in practice; this was not measured against every kind.
import Foundation
import Domain

public struct LiveStateRule: Sendable {
    /// Seconds without a frame (while still connected) after which a receiving source counts as lost.
    public static let silenceLimit = 5.0

    public private(set) var state: LiveSourceState = .connecting
    private var lastFrameAt: Double?

    public init() {}

    /// A video frame arrived. Returns the new state when it changed, else nil.
    public mutating func frameArrived(at now: Double) -> LiveSourceState? {
        lastFrameAt = now
        guard state != .receiving else { return nil }
        state = .receiving
        return state
    }

    /// Nothing arrived in the last wait: looks at the connection count and the silence. Returns the new state when it changed, else nil.
    public mutating func observe(connections: Int, at now: Double) -> LiveSourceState? {
        guard state == .receiving, let last = lastFrameAt else { return nil }
        guard connections <= 0 || now - last >= Self.silenceLimit else { return nil }
        state = .lost(since: last)
        return state
    }
}
