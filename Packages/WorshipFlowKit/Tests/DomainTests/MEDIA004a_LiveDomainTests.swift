// MEDIA-004a (MEDIA): the values a live source is described with, and how the `live` kind sits among the layers. A live item is visual, has no marks,
// never ends, and is a scene medium of its own; the scenes a library without live items makes are written as before.
import Testing
import Foundation
import Domain

@Suite struct MEDIA004a_LiveDomainTests {
    private func live(_ name: String = "STUDIO (Camera 1)") -> MediaAsset {
        MediaAsset(name: "Camera 1", kind: .live, path: name, markIn: 3, markOut: 9)
    }

    @Test func liveIsAMediaKindWithTheRawValueLive() throws {
        #expect(MediaKind.allCases.contains(.live) && MediaKind.live.rawValue == "live")
        #expect(try JSONDecoder().decode(MediaKind.self, from: Data(#""live""#.utf8)) == .live)
    }

    @Test func aLiveItemIsVisualAndNamesALiveSceneMedium() {
        let asset = live()
        let selection = MediaSelection.forPlayback(asset)
        #expect(selection.isVisual && selection.kind == .live)
        #expect(selection.markIn == nil && selection.markOut == nil)          // never marks, even if a row held some
        var layers = MediaLayers()
        layers.setBackground(selection, at: 10)
        #expect(layers.background?.selection.assetID == asset.id)
        var state = ShowState()
        state.apply(.load(ShowDeck(presentationID: UUID(), slides: [SlideContent(primary: "one")])))
        state.apply(.trigger(index: 0))
        let scene = SceneComposer.scene(for: .audience, state: state, theme: .fullScreen, look: .standard, props: [], media: layers)
        #expect(scene.backgroundMedia == .live(asset.id))
        // Blackout and Clear background take it away from the scene exactly as they do a video's.
        var dark = state; dark.apply(.blackout)
        #expect(SceneComposer.scene(for: .audience, state: dark, theme: .fullScreen, look: .standard, props: [], media: layers).backgroundMedia == nil)
    }

    @Test func aLiveForegroundNeverEndsByTheClock() {
        var layers = MediaLayers()
        layers.startForeground(MediaSelection.forPlayback(live()), at: 0)
        #expect(layers.tick(at: 1_000_000) == false)
        #expect(layers.foreground != nil)
    }

    @Test func theSceneMediaEncodingOfVideoAndPictureIsAsBefore() throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-0000000000AB")!
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let video = String(decoding: try encoder.encode(SceneMedia.video(id)), as: UTF8.self)
        let image = String(decoding: try encoder.encode(SceneMedia.image(id)), as: UTF8.self)
        #expect(video == #"{"video":{"_0":"00000000-0000-0000-0000-0000000000AB"}}"#)
        #expect(image == #"{"image":{"_0":"00000000-0000-0000-0000-0000000000AB"}}"#)
        #expect(try JSONDecoder().decode(SceneMedia.self, from: encoder.encode(SceneMedia.live(id))) == .live(id))
    }

    @Test func theSourceNameIsStoredInThePathAndOnlyALiveItemHasOne() {
        #expect(live("A (B)").liveSourceName == "A (B)")
        #expect(MediaAsset(name: "v", kind: .video, path: "/x.mov").liveSourceName == nil)
    }

    // MARK: Status words

    @Test func aReceivingSourceHasNothingToTell() {
        let status = LiveSourceStatus(sourceName: "S", state: .receiving, hasReceived: true, openedAt: 0)
        #expect(status.operatorText(at: 100) == nil && !status.needsAttention(at: 100) && status.badge(at: 100) == "Live")
    }

    @Test func aLostSourceNamesTheSourceAndHowLongAgo() throws {
        let status = LiveSourceStatus(sourceName: "STUDIO (Camera 1)", state: .lost(since: 100), hasReceived: true, openedAt: 0)
        let text = try #require(status.operatorText(at: 112))
        #expect(text.contains("Source lost") && text.contains("STUDIO (Camera 1)") && text.contains("12 s ago") && text.contains("last picture"))
        #expect(status.needsAttention(at: 112) && status.badge(at: 112) == "Lost")
        #expect(try #require(status.operatorText(at: 100 + 190)).contains("3 min ago"))
        #expect(try #require(status.operatorText(at: 100 + 7300)).contains("2 h ago"))
        #expect(try #require(status.operatorText(at: 50)).contains("0 s ago"))          // a clock that stepped back does not print a negative time
    }

    @Test func aSourceNeverSeenIsConnectingFirstThenNotFound() throws {
        let status = LiveSourceStatus(sourceName: "S", state: .connecting, hasReceived: false, openedAt: 10)
        #expect(status.operatorText(at: 12) == nil && status.badge(at: 12) == "Connecting")
        let text = try #require(status.operatorText(at: 10 + LiveSourceStatus.notFoundAfter))
        #expect(text.contains("Source not found") && text.contains("\"S\"") && text.contains("show nothing"))
        #expect(status.badge(at: 20) == "Not found")
    }

    // MARK: What the Media tab offers

    @Test func aBuildThatCannotConnectOffersNoEntry() {
        let entry = LiveSourceEntry(availability: .notBuilt)
        #expect(!entry.isShown && !entry.isEnabled && entry.message == nil)
    }

    @Test func anAvailableBuildOffersTheEntry() {
        let entry = LiveSourceEntry(availability: .available)
        #expect(entry.isShown && entry.isEnabled && entry.message == nil && entry.linkText == nil)
    }

    @Test func aMissingRuntimeShowsTheEntryWithTheMessageAndTheLinkTextButCannotStartThePicker() {
        let entry = LiveSourceEntry(availability: .runtimeMissing(downloadText: "Download the runtime from example.test"))
        #expect(entry.isShown && !entry.isEnabled)
        #expect(entry.message?.contains("not installed") == true && entry.linkText == "Download the runtime from example.test")
    }
}
