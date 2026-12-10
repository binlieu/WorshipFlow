// MEDIA-002: resolves a media-bin id to an open source, so a render thread can ask for "the current frame of
// asset X" without knowing about files, players or decoders.
//
// Control side (main actor): `register` the assets, then `apply` the `MediaLayers` state after every change.
// Render side (any thread): `currentPixelBuffer(for:layer:)`, a lookup that never opens a file or decodes.
import Foundation
import CoreVideo
import Domain

/// Whether the media chosen for a layer is actually reaching the screen (R9).
public enum MediaAvailability: Sendable, Equatable {
    /// Not chosen for any layer.
    case notOpen
    /// Chosen and opening, or open and waiting for the first frame.
    case starting
    /// Open and has produced at least one frame (a still: decoded).
    case delivering
    /// Could not be opened or decoded, or the player failed after opening.
    case failed(String)
    /// Playing but not advancing, and re-seeking did not help.
    case stalled
}

// @unchecked Sendable: all mutable state is guarded by `lock`; sources are themselves thread-safe.
public final class MediaRegistry: @unchecked Sendable {
    private struct Location {
        var kind: MediaKind
        var url: URL
        var duration: Double?
        /// MEDIA-004a: the source name of a live item (its `path`); nil for every other kind.
        var liveName: String? = nil
    }

    private struct Slot {
        var assetID: UUID
        var source: VideoPlayerSource?     // nil for a still
        /// MEDIA-004a: the source this slot holds a receiver lease on (a live item).
        var liveName: String? = nil
        /// UI-007d: the marks the source was opened with. A clip chosen again with other marks is opened again.
        var markIn: Double? = nil
        var markOut: Double? = nil
    }

    /// Stills decoded so far, least recently used dropped first. Stills the layers use are never dropped.
    private struct StillEntry {
        var buffer: CVPixelBuffer
        var lastUsed: Int
    }

    public static let defaultStillLimit = 8

    private let lock = NSLock()
    private let stillLimit: Int
    private let decodeQueue = DispatchQueue(label: "WorshipFlow.media.stills", qos: .userInitiated)
    private var locations: [UUID: Location] = [:]
    private var slots: [MediaLayerSlot: Slot] = [:]
    private var stills: [UUID: StillEntry] = [:]
    private var decoding: Set<UUID> = []
    private var failed: Set<UUID> = []
    private var useCounter = 0
    private var foregroundEnded: (@Sendable () -> Void)?
    private var foregroundVolume: Float = 1
    private var foregroundMuted = false
    private var backgroundVolume: Float = 1
    /// MEDIA-010: a background video is muted until the operator says otherwise.
    private var backgroundMuted = true
    private var audioDeviceUID: String?
    private var availabilityChanged: (@Sendable (UUID, MediaAvailability) -> Void)?
    /// UI-007c: the players behind video objects on slides (separate from the two layer slots).
    public let objectVideos = ObjectVideoPlayers()
    // MEDIA-004a: live sources. One receiver per source name, shared by every use (a layer, a video object, the Media tab's preview) and closed when
    // the last use lets go. Nothing is open while nothing uses a live item.
    private let liveBoundary: any LiveSourceBoundary
    private let liveClock: @Sendable () -> Double
    private var liveLeases: [String: LiveLease] = [:]
    /// The live items used as video objects, with the source name each holds a lease on.
    private var liveObjectNames: [UUID: String] = [:]
    private var livePreview: (assetID: UUID, name: String)?
    private var liveStatusChanged: (@Sendable (UUID, LiveSourceStatus?) -> Void)?

    /// One open receiver and how many uses hold it. `receiver` is nil when this build cannot connect (the use is kept so the operator sees why).
    private final class LiveLease: @unchecked Sendable {
        let name: String
        let receiver: (any LiveSourceReceiver)?
        let openedAt: Double
        var uses = 0
        init(name: String, receiver: (any LiveSourceReceiver)?, openedAt: Double) {
            self.name = name
            self.receiver = receiver
            self.openedAt = openedAt
        }
    }

    public init(stillLimit: Int = MediaRegistry.defaultStillLimit, liveSources: any LiveSourceBoundary = NotBuiltLiveSources(),
                liveClock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.stillLimit = max(2, stillLimit)
        self.liveBoundary = liveSources
        self.liveClock = liveClock
    }

    // MARK: Assets

    public func register(_ asset: MediaAsset) {
        if let name = asset.liveSourceName { register(id: asset.id, liveSourceName: name); return }
        register(id: asset.id, kind: asset.kind, url: URL(fileURLWithPath: asset.path), duration: asset.duration)
    }

    /// MEDIA-004a: registers a live item by its source name. A name that changed while a receiver was open is not followed: the next use opens the new name.
    public func register(id: UUID, liveSourceName name: String) {
        lock.lock(); defer { lock.unlock() }
        locations[id] = Location(kind: .live, url: URL(fileURLWithPath: "/"), duration: nil, liveName: name)
        failed.remove(id)
    }

    public func register(id: UUID, kind: MediaKind, url: URL, duration: Double? = nil) {
        lock.lock(); defer { lock.unlock() }
        locations[id] = Location(kind: kind, url: url, duration: duration)
        failed.remove(id)
    }

    /// Forgets an asset and closes whatever was open for it.
    public func unregister(_ id: UUID) {
        lock.lock()
        locations[id] = nil
        stills[id] = nil
        failed.remove(id)
        let closing = slots.filter { $0.value.assetID == id }.map(\.key)
        let leased = closing.compactMap { slots[$0]?.liveName }
        for slot in closing { slots[slot] = nil }
        let objectName = liveObjectNames.removeValue(forKey: id)
        let previewName = livePreview?.assetID == id ? livePreview?.name : nil
        if previewName != nil { livePreview = nil }
        lock.unlock()
        for name in leased + [objectName, previewName].compactMap({ $0 }) { releaseLive(name, for: id) }          // MEDIA-004a
        objectVideos.close(id)          // UI-007c
    }

    // MARK: Availability (R9)

    /// Whether the media chosen for a layer is reaching the screen. Pollable from any thread; cheap. A video is
    /// `.delivering` once an output has pulled at least one frame from it, so it reads `.starting` while no screen is
    /// open. `.failed` covers a missing or unreadable file, a file that opened but cannot be decoded, and a player
    /// that failed mid-clip; `.stalled` a clip that is not advancing and could not be restarted.
    public func availability(of id: UUID) -> MediaAvailability {
        lock.lock()
        if failed.contains(id) { lock.unlock(); return .failed("The file is missing or could not be opened.") }
        if let name = locations[id]?.liveName {          // MEDIA-004a: a live source never "fails": a lost one holds its last frame (see `liveStatus`)
            let used = slots.values.contains { $0.assetID == id } || liveObjectNames[id] != nil
            let receiver = liveLeases[name]?.receiver
            lock.unlock()
            guard used else { return .notOpen }
            return (receiver?.snapshot().hasReceived ?? false) ? .delivering : .starting
        }
        let held = slots.values.filter { $0.assetID == id }
        let stillReady = stills[id] != nil
        let stillDecoding = decoding.contains(id)
        lock.unlock()
        guard !held.isEmpty else { return .notOpen }
        var worst: MediaAvailability = .delivering
        func severity(_ a: MediaAvailability) -> Int {
            switch a { case .failed: return 3; case .stalled: return 2; case .starting: return 1; default: return 0 }
        }
        for slot in held {
            let state: MediaAvailability
            if let source = slot.source {                          // AVFoundation state is read with the lock released
                switch source.playbackHealth {
                case .failed(let why): state = .failed(why)
                case .stalled: state = .stalled
                case .healthy: state = source.deliveredFrameCount > 0 ? .delivering : .starting
                }
            } else {
                state = stillReady ? .delivering : (stillDecoding ? .starting : .starting)
            }
            if severity(state) > severity(worst) { worst = state }
        }
        return worst
    }

    /// `availability(of:)` for every asset a layer holds or that failed to open.
    public func availabilitySnapshot() -> [UUID: MediaAvailability] {
        lock.lock()
        let ids = Set(slots.values.map(\.assetID)).union(failed)
        lock.unlock()
        return Dictionary(uniqueKeysWithValues: ids.map { ($0, availability(of: $0)) })
    }

    /// Called whenever an asset's availability turns into `.failed` or `.stalled`, or a still finishes decoding. May
    /// run on any thread; read `availability(of:)` for the current value.
    public func setOnAvailabilityChange(_ handler: (@Sendable (UUID, MediaAvailability) -> Void)?) {
        lock.lock(); availabilityChanged = handler; lock.unlock()
    }

    private func notifyAvailability(_ id: UUID) {
        lock.lock(); let handler = availabilityChanged; lock.unlock()
        guard let handler else { return }
        handler(id, availability(of: id))
    }

    /// Ids that were chosen but could not be opened or decoded (missing file, unsupported content).
    /// Includes a clip whose player failed or stalled after opening (R9).
    public var unavailableAssetIDs: Set<UUID> {
        lock.lock()
        var ids = failed
        let open = slots.values.compactMap { slot in slot.source.map { (slot.assetID, $0) } }
        lock.unlock()
        for (id, source) in open where source.playbackHealth != .healthy { ids.insert(id) }
        return ids
    }

    /// Called when a foreground clip reaches its end by the player's own report. May run on any thread; call
    /// `MediaLayers.tick` then, to take the foreground out of the scene.
    public func setOnForegroundEnded(_ handler: (@Sendable () -> Void)?) {
        lock.lock(); foregroundEnded = handler; lock.unlock()
    }

    /// MEDIA-001: the level of the foreground clip's audio (default output device). Applies to the open foreground
    /// source at once and to every one opened later, before it starts playing. The background has its own (`setBackgroundAudio`).
    public func setForegroundAudio(volume: Float, muted: Bool) {
        let level = volume.isFinite ? min(1, max(0, volume)) : 0
        lock.lock()
        foregroundVolume = level
        foregroundMuted = muted
        let source = slots[.foreground]?.source
        lock.unlock()
        source?.volume = level
        source?.isMuted = muted
    }

    /// MEDIA-010: the level of the background video's audio. Starts muted; applies to the open background source at once and
    /// to every one opened later, before it starts playing. Goes to the same device as the foreground clip.
    public func setBackgroundAudio(volume: Float, muted: Bool) {
        let level = volume.isFinite ? min(1, max(0, volume)) : 0
        lock.lock()
        backgroundVolume = level
        backgroundMuted = muted
        let source = slots[.background]?.source
        lock.unlock()
        source?.volume = level
        source?.isMuted = muted
    }

    /// MEDIA-006: the sound device the foreground clip's audio goes to, the same one the audio cues use (rule HW-08: one
    /// path per signal). Nil is the system default. Applies to the open foreground source at once and to every one
    /// opened later, before it starts playing. The background video follows it too.
    public func setAudioOutputDevice(uid: String?) {
        let value = (uid?.isEmpty ?? true) ? nil : uid
        lock.lock()
        audioDeviceUID = value
        let sources = [slots[.foreground]?.source, slots[.background]?.source]
        lock.unlock()
        for source in sources { source?.audioOutputDeviceUniqueID = value }
        objectVideos.setAudioDevice(uid: value)          // UI-007c
    }

    /// The device the foreground clip's audio is routed to; nil for the system default.
    public var audioOutputDeviceUID: String? { lock.lock(); defer { lock.unlock() }; return audioDeviceUID }

    // MARK: Control side

    /// Makes the open sources match `layers`: opens what was newly chosen, closes what was dropped and hands each
    /// source its transport. Cheap when nothing changed. Call it from the control side, not from a render thread.
    public func apply(_ layers: MediaLayers, at now: Double = MediaClock.now()) {
        applySlot(.background, layers.background, at: now)
        applySlot(.foreground, layers.foreground, at: now)
        trimStills()
    }

    private func applySlot(_ slot: MediaLayerSlot, _ layer: MediaLayer?, at now: Double) {
        guard let layer else {
            lock.lock(); let old = slots.removeValue(forKey: slot); lock.unlock()
            old?.source?.stop()
            if let held = old?.liveName, let asset = old?.assetID { releaseLive(held, for: asset) }          // MEDIA-004a
            return
        }
        let id = layer.selection.assetID
        lock.lock()
        let existing = slots[slot]
        let location = locations[id]
        lock.unlock()

        if let existing, existing.assetID == id, existing.markIn == layer.transport.markIn, existing.markOut == layer.transport.markOut {
            existing.source?.apply(layer.transport, at: now)
            return
        }
        existing?.source?.stop()
        if let held = existing?.liveName {              // MEDIA-004a: a live slot that is replaced lets go of its receiver first
            lock.lock(); slots[slot] = nil; lock.unlock()
            releaseLive(held, for: existing?.assetID ?? id)
        }
        guard let location, location.kind == layer.selection.kind else {
            markFailed(id, closing: slot)
            return
        }
        switch location.kind {
        case .video:
            do {
                lock.lock()
                let level = slot == .background ? backgroundVolume : foregroundVolume
                let silent = slot == .background ? backgroundMuted : foregroundMuted
                let device = audioDeviceUID
                lock.unlock()
                let source = try VideoPlayerSource(url: location.url, loops: layer.transport.loops,
                                                   duration: layer.selection.duration ?? location.duration,
                                                   muted: silent, markIn: layer.transport.markIn, markOut: layer.transport.markOut)
                source.volume = level                                // before it plays: no burst at full volume
                source.audioOutputDeviceUniqueID = device            // and none on the wrong device
                if slot == .foreground {
                    source.setOnEnded { [weak self] in self?.notifyForegroundEnded() }
                }
                source.setOnHealthChange { [weak self] _ in self?.notifyAvailability(id) }
                lock.lock(); slots[slot] = Slot(assetID: id, source: source, markIn: layer.transport.markIn, markOut: layer.transport.markOut); failed.remove(id); lock.unlock()
                source.apply(layer.transport, at: now)
            } catch {
                markFailed(id, closing: slot)
            }
        case .image:
            lock.lock(); slots[slot] = Slot(assetID: id, source: nil); lock.unlock()
            requestStill(id, url: location.url)
        case .live:
            let name = location.liveName ?? ""
            lock.lock(); slots[slot] = Slot(assetID: id, source: nil, liveName: name); failed.remove(id); lock.unlock()
            acquireLive(name, for: id)
        case .audio:
            markFailed(id, closing: slot)
        }
    }

    private func markFailed(_ id: UUID, closing slot: MediaLayerSlot) {
        lock.lock(); slots[slot] = nil; failed.insert(id); lock.unlock()
        notifyAvailability(id)
    }

    private func notifyForegroundEnded() {
        lock.lock(); let handler = foregroundEnded; lock.unlock()
        handler?()
    }

    /// The source playing in `slot`, for diagnostics and tests. Nil for a still or an empty slot.
    public func videoSource(in slot: MediaLayerSlot) -> VideoPlayerSource? {
        lock.lock(); defer { lock.unlock() }
        return slots[slot]?.source
    }

    /// Closes everything. Registered assets stay registered.
    public func closeAll() {
        lock.lock()
        let open = slots.values.compactMap(\.source)
        let leased = slots.values.compactMap { slot in slot.liveName.map { ($0, slot.assetID) } }
            + liveObjectNames.map { ($0.value, $0.key) } + (livePreview.map { [($0.name, $0.assetID)] } ?? [])
        slots.removeAll()
        stills.removeAll()
        failed.removeAll()
        liveObjectNames.removeAll()
        livePreview = nil
        lock.unlock()
        for source in open { source.stop() }
        for (name, id) in leased { releaseLive(name, for: id) }          // MEDIA-004a
        objectVideos.closeAll()          // UI-007c
    }

    // MARK: Render side

    /// UI-007c: the newest frame of the clip a video object names, or nil when there is none yet. Never opens a file and never waits.
    public func currentObjectPixelBuffer(for assetID: UUID) -> CVPixelBuffer? {
        lock.lock()
        let liveName = liveObjectNames[assetID]          // MEDIA-004a: a live item as a video object
        let lease = liveName.flatMap { liveLeases[$0] }
        lock.unlock()
        if liveName != nil { return lease?.receiver?.latestPixelBuffer() }
        return objectVideos.pixelBuffer(for: assetID)
    }

    /// The frame to draw for `media` in `layer`, or nil when there is none yet (still decoding, player not ready,
    /// file unavailable, or the media is not what that layer currently holds). Never opens a file and never waits.
    public func currentPixelBuffer(for media: SceneMedia, layer: MediaLayerSlot) -> CVPixelBuffer? {
        lock.lock()
        guard let slot = slots[layer], slot.assetID == media.assetID else { lock.unlock(); return nil }
        switch media {
        case .video:
            let source = slot.source
            lock.unlock()
            return source?.latestPixelBuffer()
        case .live:
            let lease = slot.liveName.flatMap { liveLeases[$0] }
            lock.unlock()
            return lease?.receiver?.latestPixelBuffer()          // a reference to the newest frame: no copy, no wait
        case .image:
            useCounter += 1
            let counter = useCounter
            defer { lock.unlock() }
            guard var entry = stills[media.assetID] else { return nil }
            entry.lastUsed = counter
            stills[media.assetID] = entry
            return entry.buffer
        }
    }

    // MARK: Stills

    private func requestStill(_ id: UUID, url: URL) {
        lock.lock()
        if stills[id] != nil || decoding.contains(id) { lock.unlock(); return }
        decoding.insert(id)
        lock.unlock()
        decodeQueue.async { [weak self] in
            let buffer = StillImageLoader.pixelBuffer(url: url)
            guard let self else { return }
            self.lock.lock()
            self.decoding.remove(id)
            if let buffer, self.locations[id] != nil {
                self.useCounter += 1
                self.stills[id] = StillEntry(buffer: buffer, lastUsed: self.useCounter)
                self.failed.remove(id)
            } else if buffer == nil {
                self.failed.insert(id)
            }
            self.lock.unlock()
            self.notifyAvailability(id)
        }
    }

    /// Keeps the number of decoded stills bounded. A still held by a layer is never dropped.
    private func trimStills() {
        lock.lock(); defer { lock.unlock() }
        let held = Set(slots.values.map(\.assetID))
        while stills.count > stillLimit {
            guard let victim = stills.filter({ !held.contains($0.key) }).min(by: { $0.value.lastUsed < $1.value.lastUsed }) else { return }
            stills[victim.key] = nil
        }
    }

    /// Number of decoded stills held (tests and diagnostics).
    public var decodedStillCount: Int { lock.lock(); defer { lock.unlock() }; return stills.count }
}


// MARK: Live sources (MEDIA-004a)

extension MediaRegistry {
    /// Called when the state of a live item changes (a receiver opened, connected, lost, came back) and with nil when its last use let go. May run on
    /// any thread. A live source being lost never takes anything off a layer: the last frame stays.
    public func setOnLiveStatusChange(_ handler: (@Sendable (UUID, LiveSourceStatus?) -> Void)?) {
        lock.lock(); liveStatusChanged = handler; lock.unlock()
    }

    /// The status of a live item that something uses now; nil when nothing does (or the item is not live).
    public func liveStatus(of assetID: UUID) -> LiveSourceStatus? {
        lock.lock()
        let name = locations[assetID]?.liveName
        let lease = name.flatMap { liveLeases[$0] }
        lock.unlock()
        guard let name, let lease else { return nil }
        return Self.status(of: lease, name: name)
    }

    /// `liveStatus` for every live item in use.
    public func liveStatusSnapshot() -> [UUID: LiveSourceStatus] {
        lock.lock()
        let ids = locations.compactMap { $0.value.liveName == nil ? nil : $0.key }
        lock.unlock()
        var out: [UUID: LiveSourceStatus] = [:]
        for id in ids { if let status = liveStatus(of: id) { out[id] = status } }
        return out
    }

    /// How many receivers are open now (a source used twice counts once).
    public var openLiveReceiverCount: Int { lock.lock(); defer { lock.unlock() }; return liveLeases.values.filter { $0.receiver != nil }.count }

    /// MEDIA-004a: the live items used as video objects by the screens' scenes. Opens a receiver for each new one and lets go of the ones no longer named.
    /// Control side only. The caller leaves the set as it was while the objects are only hidden (Blackout, Clear), as it does for object videos.
    public func applyLiveObjects(_ assetIDs: Set<UUID>) {
        lock.lock()
        let current = liveObjectNames
        let wanted = assetIDs.compactMap { id in locations[id]?.liveName.map { (id, $0) } }
        lock.unlock()
        let wantedIDs = Set(wanted.map { $0.0 })
        for (id, name) in current where !wantedIDs.contains(id) {
            lock.lock(); liveObjectNames[id] = nil; lock.unlock()
            releaseLive(name, for: id)
        }
        for (id, name) in wanted where current[id] == nil {
            lock.lock(); liveObjectNames[id] = name; lock.unlock()
            acquireLive(name, for: id)
        }
    }

    /// MEDIA-004a: the live item the Media tab's preview shows now (nil for none). One at a time; opening it is a use like any other.
    public func setLivePreview(_ assetID: UUID?) {
        lock.lock()
        let old = livePreview
        let name = assetID.flatMap { locations[$0]?.liveName }
        if let assetID, let name { livePreview = (assetID, name) } else { livePreview = nil }
        let unchanged = old?.assetID == livePreview?.assetID
        lock.unlock()
        if unchanged { return }
        if let old { releaseLive(old.name, for: old.assetID) }
        if let assetID, let name { acquireLive(name, for: assetID) }
    }

    /// The newest frame of a live item that something uses (the preview, a layer), by item. Only looks up.
    public func livePixelBuffer(for assetID: UUID) -> CVPixelBuffer? {
        lock.lock()
        let lease = locations[assetID]?.liveName.flatMap { liveLeases[$0] }
        lock.unlock()
        return lease?.receiver?.latestPixelBuffer()
    }

    fileprivate func acquireLive(_ name: String, for assetID: UUID) {
        lock.lock()
        if let lease = liveLeases[name] { lease.uses += 1; lock.unlock(); notifyLive(name); return }
        lock.unlock()
        let receiver = try? liveBoundary.openReceiver(sourceName: name)       // never blocks (the boundary's rule); outside the lock all the same
        let lease = LiveLease(name: name, receiver: receiver, openedAt: liveClock())
        lock.lock()
        if let existing = liveLeases[name] {
            existing.uses += 1
            lock.unlock()
            receiver?.close()
            notifyLive(name)
            return
        }
        lease.uses = 1
        liveLeases[name] = lease
        lock.unlock()
        receiver?.setOnStateChange { [weak self] _ in self?.notifyLive(name) }
        notifyLive(name)
    }

    fileprivate func releaseLive(_ name: String, for assetID: UUID) {
        lock.lock()
        guard let lease = liveLeases[name] else { lock.unlock(); return }
        lease.uses -= 1
        let gone = lease.uses <= 0
        if gone { liveLeases[name] = nil }
        lock.unlock()
        if gone {
            lease.receiver?.setOnStateChange(nil)
            lease.receiver?.close()
        }
        notifyLive(name)
    }

    /// Tells the handler about every registered item with this source name.
    private func notifyLive(_ name: String) {
        lock.lock()
        let handler = liveStatusChanged
        let ids = locations.filter { $0.value.liveName == name }.map { $0.key }
        let lease = liveLeases[name]
        lock.unlock()
        guard let handler else { return }
        let status = lease.map { Self.status(of: $0, name: name) }
        for id in ids { handler(id, status) }
    }

    private static func status(of lease: LiveLease, name: String) -> LiveSourceStatus {
        guard let receiver = lease.receiver else {
            return LiveSourceStatus(sourceName: name, state: .connecting, hasReceived: false, openedAt: lease.openedAt)
        }
        let snap = receiver.snapshot()
        return LiveSourceStatus(sourceName: name, state: snap.state, hasReceived: snap.hasReceived, openedAt: lease.openedAt,
                                width: snap.width, height: snap.height, frameRate: snap.frameRate)
    }
}
