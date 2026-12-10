// MEDIA-004a (MEDIA): live sources in the operator model. Adding one to the bin by name, using it wherever a video is used, no marks, no file checks,
// what the operator is told when a source is lost or never found, the Media tab's preview, and the picker that runs the finder only while it is open.
import Testing
import Foundation
import Domain
import Persistence
@testable import OperatorCore

final class CountingFinder: LiveSourceFinder, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<[LiveSourceInfo]>.Continuation?
    private(set) var starts = 0
    private(set) var stops = 0
    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return continuation != nil }
    func start() -> AsyncStream<[LiveSourceInfo]> {
        let (stream, c) = AsyncStream<[LiveSourceInfo]>.makeStream()
        lock.lock(); starts += 1; continuation = c; lock.unlock()
        c.yield([LiveSourceInfo(name: "STUDIO (Camera 1)", address: "10.0.0.5")])
        return stream
    }
    func stop() { lock.lock(); stops += 1; let c = continuation; continuation = nil; lock.unlock(); c?.finish() }
    func send(_ list: [LiveSourceInfo]) { lock.lock(); let c = continuation; lock.unlock(); c?.yield(list) }
}

@MainActor
@Suite struct MEDIA004a_LiveModelTests {
    private func settle(_ check: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<500 { if check() { return true }; await Task.yield(); try? await Task.sleep(nanoseconds: 2_000_000) }
        return check()
    }

    // MARK: The bin

    @Test func aLiveSourceIsAddedByNameWithoutProbingAndTheSameNameIsOneItem() async throws {
        let rig = try MediaRig()
        let added = try #require(await rig.model.addLiveSource(named: "  STUDIO (Camera 1)  "))
        #expect(added.kind == .live && added.path == "STUDIO (Camera 1)" && added.name == "STUDIO (Camera 1)")
        #expect(added.duration == nil && added.bookmark == nil && added.markIn == nil)
        let again = try #require(await rig.model.addLiveSource(named: "STUDIO (Camera 1)", label: "Stage camera"))
        #expect(again.id == added.id && rig.model.assets.count == 1)
        let labelled = try #require(await rig.model.addLiveSource(named: "STUDIO (Camera 2)", label: " Stage camera "))
        #expect(labelled.name == "Stage camera" && labelled.liveSourceName == "STUDIO (Camera 2)")
        #expect(try await rig.store.mediaAssets(kind: .live).count == 2)
        #expect(rig.model.lastError == nil)
    }

    @Test func aBlankOrTooLongNameIsRefusedWithAMessageAndNothingIsAdded() async throws {
        let rig = try MediaRig()
        #expect(await rig.model.addLiveSource(named: "   ") == nil)
        #expect(rig.model.lastError?.contains("name of the live source") == true)
        rig.model.dismissError()
        #expect(await rig.model.addLiveSource(named: String(repeating: "x", count: MediaModel.maxLiveSourceNameLength + 1)) == nil)
        #expect(rig.model.lastError?.contains("longer than") == true)
        #expect(rig.model.assets.isEmpty)
    }

    @Test func aLiveItemIsListedUnderVideosAndAllMedia() async throws {
        let rig = try MediaRig()
        _ = await rig.add("loop.mov"); _ = await rig.add("cross.png")
        let live = try #require(await rig.model.addLiveSource(named: "S"))
        rig.model.kindFilter = .video
        #expect(rig.model.visibleAssets.contains { $0.id == live.id } && rig.model.visibleAssets.count == 2)
        rig.model.kindFilter = .image
        #expect(!rig.model.visibleAssets.contains { $0.id == live.id })
        let entries = MediaBinCategories.entries(kinds: rig.model.assets.map(\.kind))
        #expect(entries.first { $0.kind == .video }?.count == 2 && entries.first { $0.kind == nil }?.count == 3)
        #expect(MediaDockTab.videos.includes(.live) && MediaDockTab.backgrounds.includes(.live) && !MediaDockTab.images.includes(.live) && !MediaDockTab.audio.includes(.live))
    }

    @Test func aLiveItemIsNeverOfflineAndNeverNeedsItsFileChecked() async throws {
        let rig = try MediaRig()
        let live = try #require(await rig.model.addLiveSource(named: "STUDIO (Camera 1)"))
        rig.files.lose(live.path)                  // the file check would say "missing" for any path it were asked about
        await rig.model.refreshOffline()
        #expect(rig.model.offlineIDs.isEmpty && rig.model.offlineSummary == nil)
        rig.model.setBackground(live.id)
        #expect(rig.model.lastError == nil && rig.model.layers.background?.selection.kind == .live)
    }

    @Test func aLiveItemRefusesMarksAndSaysSo() async throws {
        let rig = try MediaRig()
        let live = try #require(await rig.model.addLiveSource(named: "S"))
        await rig.model.setMarkIn(2, for: live.id)
        #expect(rig.model.lastError?.contains("live source") == true)
        #expect(rig.model.asset(live.id)?.markIn == nil)
        #expect(try await rig.store.mediaAssets(kind: .live).first?.markIn == nil)
    }

    // MARK: Show semantics: the same as a video's

    @Test func aLiveItemPlaysAsBackgroundAndForegroundAndStopEndsTheForegroundOnly() async throws {
        let rig = try MediaRig()
        let live = try #require(await rig.model.addLiveSource(named: "S"))
        rig.model.showStateChanged(isLive: true)
        rig.model.setBackground(live.id)
        #expect(rig.model.startForeground(live.id) == nil)
        #expect(rig.model.layers.background?.selection.assetID == live.id && rig.model.layers.foreground?.selection.assetID == live.id)
        // Nothing in the transport ends it by the clock: no duration, no end.
        #expect(rig.model.foregroundReadout(at: rig.clock.now() + 1_000_000)?.status == .playing)
        rig.model.showStateChanged(isLive: false)          // Stop
        #expect(rig.model.layers.foreground == nil && rig.model.layers.background?.selection.assetID == live.id)
        // The foreground refuses while the screens are stopped, with the same words a video gets.
        #expect(rig.model.startForeground(live.id)?.contains("Take a slide live first") == true)
    }

    @Test func everyShowStateTreatsALiveBackgroundAsItTreatsAVideo() async throws {
        let rig = try MediaRig()
        let live = try #require(await rig.model.addLiveSource(named: "S"))
        let video = await rig.add("loop.mov")
        var base = ShowState()
        base.apply(.load(ShowDeck(presentationID: UUID(), slides: [SlideContent(primary: "one")])))
        var states: [(String, ShowState)] = [("stopped", base)]
        for (name, command) in [("live", ShowCommand.trigger(index: 0)), ("blackout", .blackout), ("clear", .clear), ("clearAll", .clearAll), ("clearBackground", .clearBackground)] {
            var state = base
            state.apply(.trigger(index: 0))
            if name != "live" { state.apply(command) }
            states.append((name, state))
        }
        func shown(_ asset: MediaAsset, _ state: ShowState) -> Bool {
            rig.model.setBackground(asset.id)
            let layers = LiveMedia.playing(override: rig.model.layers, state: state, at: 0)
            return SceneComposer.scene(for: .audience, state: state, theme: .fullScreen, look: .standard, props: [], media: layers).backgroundMedia != nil
        }
        for (name, state) in states { #expect(shown(live, state) == shown(video, state), "\(name)") }
        #expect(shown(live, states.first { $0.0 == "live" }!.1))
        #expect(!shown(live, states.first { $0.0 == "blackout" }!.1) && !shown(live, states.first { $0.0 == "clearBackground" }!.1) && !shown(live, states.first { $0.0 == "stopped" }!.1))
    }

    @Test func aLiveBackgroundHasNoControllerRowAndNoSound() async throws {
        let rig = try MediaRig()
        let live = try #require(await rig.model.addLiveSource(named: "S"))
        rig.model.setBackgroundFromBin(live.id)
        #expect(rig.model.backgroundReadout() == nil)            // no scrubber, no pause: nothing dead to press
        #expect(rig.model.isBackgroundMuted)                     // a live source has no sound in this task: the bin click did not unmute
        #expect(rig.audioChanges.isEmpty)
        let icon = ClearIconState.state(for: .background, live: ClearLiveState(backgroundKind: .live, backgroundName: "S"))
        #expect(icon.enabled && icon.glyph == .film && icon.tooltip.contains("video"))
    }

    // MARK: What the operator is told

    @Test func aLostSourceIsReportedWithItsNameAndHowLongAgoAndLayersAreUntouched() async throws {
        let rig = try MediaRig()
        let live = try #require(await rig.model.addLiveSource(named: "STUDIO (Camera 1)", label: "Stage camera"))
        rig.model.setBackground(live.id)
        let before = rig.layerChanges.count
        rig.model.setLiveStatus(LiveSourceStatus(sourceName: "STUDIO (Camera 1)", state: .receiving, hasReceived: true, openedAt: 0), for: live.id)
        #expect(rig.model.liveNotices(at: 100).isEmpty)
        rig.model.setLiveStatus(LiveSourceStatus(sourceName: "STUDIO (Camera 1)", state: .lost(since: 90), hasReceived: true, openedAt: 0), for: live.id)
        let notice = try #require(rig.model.liveNotices(at: 102).first)
        #expect(notice.itemName == "Stage camera" && notice.text.contains("STUDIO (Camera 1)") && notice.text.contains("12 s ago"))
        #expect(rig.model.liveBadge(for: live.id, at: 102) == "Lost")
        #expect(rig.model.layers.background?.selection.assetID == live.id && rig.layerChanges.count == before)       // the screens are not blanked
        rig.model.setLiveStatus(nil, for: live.id)
        #expect(rig.model.liveNotices(at: 200).isEmpty && rig.model.liveBadge(for: live.id, at: 200) == "Live source")
    }

    @Test func aSourceNeverFoundIsReportedAfterAWhile() async throws {
        let rig = try MediaRig()
        let live = try #require(await rig.model.addLiveSource(named: "Nowhere"))
        rig.model.setLiveStatus(LiveSourceStatus(sourceName: "Nowhere", state: .connecting, hasReceived: false, openedAt: 50), for: live.id)
        #expect(rig.model.liveNotices(at: 52).isEmpty && rig.model.liveBadge(for: live.id, at: 52) == "Connecting")
        #expect(rig.model.liveNotices(at: 60).first?.text.contains("Source not found") == true)
    }

    // MARK: The preview

    @Test func theMediaTabPreviewShowsALiveSourceThroughItsReceiverNotTheFilePlayer() {
        let player = FakePreviewPlayer()
        let preview = MediaPreviewModel(player: player, silent: true)
        var calls: [UUID?] = []
        preview.onLivePreviewChange = { calls.append($0) }
        let live = MediaAsset(name: "Cam", kind: .live, path: "S")
        let video = MediaAsset(name: "v", kind: .video, path: "/m/v.mov", duration: 5)
        preview.select(live)
        #expect(calls == [live.id] && player.log.isEmpty)
        #expect(preview.asset?.id == live.id)
        let controls = PreviewControls.for(kind: .live)
        #expect(controls.showsPicture && !controls.showsTransport && !controls.hasMute && !controls.hasLoop && !controls.hasScrubber)
        #expect(PreviewSendActions.available(for: .live, showIsLive: true) == PreviewSendActions(background: true, foreground: true, playLive: false))
        preview.togglePlay()                                   // nothing to play or pause
        #expect(player.log.isEmpty)
        preview.select(video)
        #expect(calls == [live.id, nil] && player.log.first == "open /m/v.mov")
        preview.select(live)
        #expect(calls == [live.id, nil, live.id] && player.log.contains("close"))
        preview.select(nil)
        #expect(calls.last == .some(nil))
    }

    // MARK: The picker

    @Test func theFinderRunsOnlyWhileThePickerIsOpen() async throws {
        let finder = CountingFinder()
        let picker = LiveSourcePickerModel(finder: finder, availability: .available)
        #expect(finder.starts == 0 && !finder.isRunning)
        picker.open(); picker.open()
        #expect(finder.starts == 1 && finder.isRunning)
        #expect(await settle { picker.sources.count == 1 })
        #expect(picker.sources.first?.name == "STUDIO (Camera 1)" && picker.note == nil)
        finder.send([])
        #expect(await settle { picker.sources.isEmpty })
        #expect(picker.note?.contains("Type the name") == true)
        picker.manualName = "  Typed Name "
        #expect(picker.nameToAdd == "Typed Name")
        picker.close()
        #expect(finder.stops == 1 && !finder.isRunning && picker.sources.isEmpty && picker.manualName.isEmpty)
        picker.close()
        #expect(finder.stops == 1)
    }

    @Test func aBuildThatCannotConnectNeverStartsTheFinder() {
        let finder = CountingFinder()
        let notBuilt = LiveSourcePickerModel(finder: finder, availability: .notBuilt)
        notBuilt.open()
        #expect(finder.starts == 0 && !notBuilt.isOpen && !notBuilt.entry.isShown)
        let missing = LiveSourcePickerModel(finder: finder, availability: .runtimeMissing(downloadText: "Get it from example.test"))
        missing.open()
        #expect(finder.starts == 0 && !missing.isOpen && missing.note?.contains("not installed") == true && missing.entry.linkText == "Get it from example.test")
    }
}
