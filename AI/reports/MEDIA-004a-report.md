# MEDIA-004a report: live sources (network video input), everything up to the bridge

Feature ID: MEDIA-004a (MEDIA, SYS, LIB). Model: Sonnet. One agent in the main folder; no git state change (the coordinator commits); `docs/`, `AI/specs/`, `Vendor/`, `dist/`, `.claude/`, `Bibles/` not edited. No NDI header, library, network code or download. Migration v16 and `MediaKind.live` are owned by this task.
Verification levels: Implemented and Unit Tested for items 1 to 5; item 6 Implemented (views built and compiled, presentation logic Unit Tested, views not exercised by hand); Simulated only through the fake (threads and counters). Nothing is Hardware Verified or Live-Service Verified. A second device sending on the network has not been seen.
Item 7: not seen running (see below and the hands-on list).

## Result of the gate

`./scripts/check.sh; echo CHECK_EXIT=$?` was run six times (with `WF_DERIVED_DATA` pointing at a scratch folder) and **never reached CHECK_EXIT=0**: every run stopped in the package tests (`swift test`, 3762 tests in 597 suites = the 3713 of build 224's FIX-AC report plus the 49 new ones) on timing tests, and `set -e` then stopped the script before the app builds. The machine carried a load average of 15 to 19 from other processes (a file watcher, Spotlight indexing, a python job) for the whole session. The failures were different each run and never in a MEDIA004a test or in a test whose literal I changed:
- run 1: `MIDIRouterTests.aHeldPadFiresOnceUntilReleased`
- run 2: `FIXE_HardwareTestTests.theRemoteAnswers409WithAReasonWhileTheTestRuns` (a local request timed out after 61 s)
- run 3: `MIDIRouterTests` (two tests)
- run 4: `ToolProcessRunnerTests.aClientThatHangsIsStopped`, `ScriptureLibraryTests.onlyTheNeededVersesAreReadFromTheLibrary`, four `FIXY_OfflineStallTests`
- run 5: `ToolProcessRunnerTests.aClientThatHangsIsStopped`, `MIDIRouterTests.aHeldPadFiresOnceUntilReleased`
- run 6: `ToolProcessRunnerTests.aClientThatHangsIsStopped`, `EngineReviewFixTests.aBrokenForegroundClipIsReportedPerAssetId` (181 s run)
Evidence these are load, not this change: (a) `swift test --skip MEDIA004a` (the old 3713 tests only) failed the same way (`MIDIRouterTests`, 2 tests) under the same load; (b) the suites above pass when run on their own (`MIDIRouterTests|ToolProcessRunnerTests|ScriptureLibraryTests|MediaAvailabilityTests|FIXY_OfflineStallTests|FIXE_HardwareTestTests`: 52 tests passed in 1.3 s; `aBrokenForegroundClipIsReportedPerAssetId` passes alone in 0.18 s). Not shown: a clean full run. The coordinator should run the gate once on a quiet machine.
What was run separately and passed (exit status read): `swift build --build-tests`; all 49 new tests; the full package suite apart from the timing tests above; `xcodegen generate`; the Debug app build (`xcodebuild ... Debug`, exit 0); the Release app build (`xcodebuild ... Release -destination platform=macOS,arch=arm64`, exit 0, no warning in the changed files); the Domain import rule grep (no match). The check's last step (Release binary free of measuring-hook strings) was not run.

## Summary per item

| Item | State |
|---|---|
| 1 Migration v16 and `MediaKind.live` | done |
| 2 The boundary (finder, receiver, availability, fake, not-built) | done |
| 3 Frames to the compositor through `MediaFrameSource` | done (registry lookup Unit Tested; not run through the Metal texture resolver, see not verified) |
| 4 Show semantics as a video | done at the model and composer level; the bin's controls hide what a live source does not have |
| 5 Source lost, never found, nothing freezes | done |
| 6 Operator interface | partly: built and compiled, presentation logic tested, views not exercised |
| 7 Seeing it | not seen running |

No item was stopped. No existing test other than the migration-version pins below needed a change.

## Test-first record

The tests were written, then run against the code as it was at the last commit, in a scratch copy of the committed tree (`git archive`, a read-only git operation; no checkout, stash or branch). The old tree cannot compile the new tests, which is the failure, by design: the thing they ask for did not exist.

- `MEDIA004a_MigrationTests` (PersistenceTests): did not compile on the old code. `MediaKind.live` and `MediaAsset.liveSourceName` did not exist, and `LibraryStore.newerMigration(in:known:)` was `private` with no `known` argument ("extra argument 'known' in call", "'newerMigration' is inaccessible due to 'private' protection level"). The migration tests were written before the migration: `v16ChangesNoTableAndNoColumnAndKeepsEveryRowByteForByte` asserts the history `v1...v16`, which the old schema (ending at v15) could not produce.
- `MEDIA004a_LiveDomainTests` (DomainTests): 75 compile errors on the old code (`MediaKind.live`, `SceneMedia.live`, `LiveSourceStatus`, `LiveSourceEntry`, `MediaAsset.liveSourceName` not found).
- `MEDIA004a_LiveSourceTests` (MediaEngineTests): did not compile (`FakeLiveSources`, `LiveSourceStatus`, `MediaRegistry(liveSources:)` not found).
- `MEDIA004a_LiveModelTests` (OperatorCoreTests): did not compile (`MediaModel.addLiveSource`, `maxLiveSourceNameLength`, `LiveSourceStatus`, `LiveSourcePickerModel`, `.live` kind not found).
- `MEDIA004a_PackageTests` (ProgramPackageTests): did not compile (`MediaKind.live`, `liveSourceName`).
- Honest limit: because the API is missing, the old code stops at compilation, so which individual assertion would fail first on old behaviour was not observed one by one. The Domain value types (`Domain/LiveSource.swift`) were drafted just before their tests were written; the tests were then verified against the old tree as above.
- On the new code, every new test passed in the final runs (list under "Tests").

## Item 1: migration v16 and `MediaKind.live`

Where a live item's source name is stored: **`mediaAsset.path`, verbatim** (`MediaAsset.liveSourceName` reads it, nil for any other kind). No new column. `bookmark`, `duration`, `pixelWidth`, `pixelHeight`, `markIn`, `markOut` stay NULL. `name` is the label the operator sees (it defaults to the source name; the store's "same path is the same item" rule makes one item per source name). Nothing secret is stored: no address, no group, no key.

- Migration `v16` (`Persistence/Schema.swift`): empty step, no table or column change. A build that knows only v15 refuses the library through the existing newer-library guard (the same message, "...last opened by a newer WorshipFlow: its data is at step v16, and this WorshipFlow reads up to step v15. Nothing was changed."). The copy before the step is taken as for v15 (ADR-0009 decision 4): name `Library before migration to v16 (was v15) <date>.sqlite`, tested.
- Test seam used for "a build that knows only v15": `LibraryStore.newerMigration(in:known:)` is now `internal` (was `private`) and takes the history the build knows (default: this build's). The test passes `v1...v15`.
- Test, v15 fixture keeps every row byte for byte: all rows of every ordinary table and the column list of each are compared before and after, including a mark, a marker, media of the three older kinds and a screen profile.
- A library without live items renders the same scene digests: the existing digest suites (`SYS015_ScenesDigestTests`, `FIXQ_PublishedScenesDigestTests`, `UI007f_ScenesDigestTests`, `UI007c_RenderDigestTests`, the UI-005h golden digests) pass unedited; `MEDIA004a_LiveDomainTests.theSceneMediaEncodingOfVideoAndPictureIsAsBefore` pins the encoded form of `SceneMedia.video` and `.image`.
- Marks: `LibraryStore.setMediaMarks` refuses a live item with `StoreError.invalidValue` as it refuses a picture (clearing marks that were never there is not an error); `MediaModel.setMarkIn/Out/clearMarks` refuse with "is a live source. It has no clip to mark". `addMediaMarker` was never refused for a picture at store level and still is not; the Media tab offers marker buttons only for a video, so a live source has none.

Existing tests whose literals I changed (data, the newest migration number only):
- `SYS015_MigrationTests`: `(1...15)` to `(1...16)` (two places, the fresh-library and the v15 step test), `inMemory ... last == "v15"` to `"v16"`, the copy name `contains("v15")` to `contains("v16")` (the name now says the step it migrates to), and the newer-build test now stands in for a build that knows up to v16: the injected step `'v16'` to `'v17'` and `LibraryFromNewerBuildError(found: "v16", known: "v15")` to `(found: "v17", known: "v16")`.
- `FIXW_MigrationBackupTests`: `last == "v15"` to `"v16"`.
No assertion was weakened.

Every switch or test over `MediaKind`, decided deliberately:
- Availability and file checks: `MediaModel.unusableReason` and the remembered-background restore skip `isAvailable` for a live item (no file to be missing). The registry's `availability(of:)` for a live item is `.notOpen`, `.starting` (no frame yet) or `.delivering`; it is never `.failed` or `.stalled`, so `reportUnavailable` and `availabilityChanged` can never take a live layer away.
- Offline checks: a live item is left out of the list the check reads and of the activation signature; it is never in `offlineIDs`. Tested with a file checker that says "missing" for the source name.
- Thumbnails: `MediaThumbnailer` throws `unsupported` for `.live`; the app's `MediaThumbnails` returns `.failed`, and the tile draws a live icon, not a warning triangle. `VideoPosters` already only makes posters for `.video`, so a live video object draws nothing in Edit's poster-based preview (the real screens draw its frame). A slide thumbnail whose own background is a live item shows the theme background (no still is taken).
- Program packages: see Item 1 package below.
- Hot folders: unchanged. A folder lists files and the prober only returns image, video or audio, so a live item never comes from a folder.
- The Media tab's preview player: no file player is opened for a live item. `MediaPreviewModel.onLivePreviewChange` (new) tells the app which live item to preview; the registry opens a receiver for it (a use like any other) and closes it when the selection moves. Controls for a live item: picture yes, transport (scrubber, loop, speaker) no, so no dead speaker control. Send buttons: background always, foreground while the show is live.
- Cues: media cues use `hasAsset` (not a sound), so a cue can play a live item; it goes through `startForeground` and so behaves as a video does. A live item in a playlist (`MediaItemSpec` kind `live`) plays the same way.
- Dock tabs and bin categories: a live item is listed under Videos and All media, and in the dock's Backgrounds and Videos tabs (`MediaBinCategories.belongs`), not as a category of its own. `MediaBinCategories.entries` is unchanged (still four entries); the Videos count includes live items.
- `ClearIcons`: a live layer is called a "video" in the Clear tooltips and gets the film glyph.
- A slide's own background may be a live item (the drop on a thumbnail accepts it); it goes through `LiveMedia.effective` and the registry like a video.

Item 1 package (program export and import):
- A live asset travels as its name only. In `program.json`, `mediaAssets[].file` (and a slide background's `file`) holds the source name, not a package path; no file is copied for it and the collector is not asked. The reader leaves live entries out of the "file must be a safe, listed package path" check. The format version stays 2: an older build reads `"kind": "live"`, cannot decode it and refuses the package as unreadable (not as newer); a version bump was not made because existing tests pin the format number and the brief did not ask for it.
- Import: `path` is the source name, kind live, marks and markers dropped with a warning sentence ("is a live source, so its marks and markers from the package were not imported"). On a Mac where the source is not on the network the item exists and reports "Source not found" when used: no error, no warning at import. A live item whose name is already in the library is not added again, and the warning says "a live source" instead of "a file".

## Item 2: the boundary

`Packages/WorshipFlowKit/Sources/MediaEngine/LiveSource/` (a folder in MediaEngine, the smaller choice; its header comment says it is the NDI boundary of ADR-0010) and `Domain/LiveSource.swift` (the values, which need no media framework, so Domain keeps its boundary rule). The interface as built, for the bridge task:

```swift
// Domain/LiveSource.swift (Foundation only)
public struct LiveSourceInfo: Sendable, Equatable, Hashable, Identifiable { name: String; address: String?; group: String? }
public enum LiveSourceState: Sendable, Equatable { case connecting, receiving, lost(since: Double) }   // seconds on the clock the registry/boundary was given
public enum LiveSourceAvailability: Sendable, Equatable { case available, runtimeMissing(downloadText: String), notBuilt }
public protocol LiveSourceFinder: Sendable {
    func start() -> AsyncStream<[LiveSourceInfo]>     // the whole current list first, then after each change; ends after stop()
    func stop()
}
public struct LiveSourceStatus     // what the operator is told: sourceName, state, hasReceived, openedAt, width/height/frameRate; operatorText(at:), badge(at:), needsAttention(at:)
public struct LiveSourceEntry      // what the Media tab offers for a given availability

// MediaEngine/LiveSource/LiveSourceBoundary.swift
public protocol LiveSourceBoundary: Sendable {
    var availability: LiveSourceAvailability { get }
    func makeFinder() -> any LiveSourceFinder                                   // not running until start()
    func openReceiver(sourceName: String) throws -> any LiveSourceReceiver      // never blocks; the source need not exist yet (stays .connecting); throws LiveSourceError.notBuilt / .runtimeMissing(String)
}
public protocol LiveSourceReceiver: AnyObject, Sendable {
    var sourceName: String { get }
    func snapshot() -> LiveSourceSnapshot        // state, width, height, frameRate, framesReceived, framesReplacedBeforeShown, isClosed
    func latestPixelBuffer() -> CVPixelBuffer?   // newest BGRA frame; only looks up
    func setOnStateChange(_ handler: (@Sendable (LiveSourceState) -> Void)?)    // state changes only, never per frame
    func close()                                  // never blocks, twice is fine
}
public final class LiveFrameBox   // a reusable "newest frame replaces the older one" holder with the two counters; store(_:frameRate:), take(), counters()
public struct NotBuiltLiveSources: LiveSourceBoundary     // availability .notBuilt, finder yields [] and ends, openReceiver throws .notBuilt
public final class FakeLiveSources: LiveSourceBoundary    // see below
```

Rules the bridge must keep (from the header comment): `openReceiver` and `close` never block; a newer frame replaces an older one and nothing queues; the receiver's lookup is a lock held only to swap a reference; frames are `kCVPixelFormatType_32BGRA`, IOSurface-backed and Metal-compatible (the resolver refuses any other format).

`FakeLiveSources(frameRate:width:height:runsThreads:clock:)`: sources are named in code (`setSource(_:present:address:)`, `dropSource`, `setStalled(_:_:)`); each open receiver runs its own thread at the stated rate (or one step per `produceFrame(for:)` with `runsThreads: false`); frames are numbered (first eight bytes carry the number, `FakeLiveSources.frameNumber(of:)`) and change colour with the number; a dropped source makes a receiving receiver `lost(since:)` and keeps its last frame; a source not on the network leaves the receiver `connecting`; a stall blocks the receiver's thread on a semaphore (frames stop, the state stays `receiving`, `close()` and lookups still return at once). Counters: `openReceiverCount`, `totalReceiversOpened`, `totalReceiversClosed`, `runningFinderCount`, `totalFinderStarts`. "Nothing runs while no picker is open and no live item is in use" is tested with them (and with a counting finder for the picker).

The real implementation in this task is `NotBuiltLiveSources`: availability `.notBuilt`.

## Item 3: frames to the compositor

`MediaRegistry(liveSources:liveClock:)` (default boundary: not built). `SceneMedia` gains `.live(UUID)`; `MediaSelection.sceneMedia` maps a live selection to it; `MediaRegistry.currentPixelBuffer(for:layer:)` serves a live item's frame for `.background` and `.foreground`, and `currentObjectPixelBuffer(for:)` for a video object. The render lookup takes the registry lock only to find the lease and returns the receiver's newest buffer reference after releasing it: no copy, no allocation, no wait. A receiver is opened when a live item is used in a layer (`apply`), as a video object (`applyLiveObjects(_:)`, control side, called by `AppModel.syncObjectVideos`; left unchanged while the objects are only hidden by Blackout or Clear, as the clips are kept), or in the Media tab's preview (`setLivePreview(_:)`), shared by source name (two uses, or two items naming one source, share one receiver) and closed when the last use lets go (`unregister`, `closeAll` too). Status for the operator: `liveStatus(of:)`, `liveStatusSnapshot()`, `setOnLiveStatusChange(_:)` (called with nil when the last use let go), `openLiveReceiverCount`. Tests use the fake and counters, not wall-clock, except the three that name a thread (waiting for a condition with a five second ceiling, never for a fixed time).

## Item 4: show semantics

A live item goes through `MediaLayers`, `LiveMedia.playing`, `SceneComposer` exactly as a video does, so Preview, Live, Blackout, Clear, Clear all, Clear background and Stop are the same code. `MEDIA004a_LiveModelTests.everyShowStateTreatsALiveBackgroundAsItTreatsAVideo` composes the scene for a live background and for a video background in stopped, live, Blackout, Clear, Clear all and Clear background and requires the same on or off in each. Stop ends a live foreground and keeps the background, as for a video (the foreground never ends by the clock: no duration). Editing never changes Live: unchanged code path. Sound: a live item has no sound in this task: a bin click on a live background does not unmute the background (the unmute is only for a video), and the strip shows no speaker or loop control, no scrubber and no restart/stop transport for it. `MediaModel.backgroundReadout` is nil for a live background, so no controller row is drawn.

## Item 5: source lost

Held frame: the registry keeps serving the receiver's last buffer; the layer is never taken off (a live source is never `.failed` or `.stalled`, so `reportUnavailable` cannot remove it). The operator is told: `LiveSourceBars` (new, `App/Sources/LiveSourceSupport.swift`) sits with the other message cards in `WorkspaceView`, so it shows in every mode, Show and Media included. The text names the source and the time: `Source lost: "STUDIO (Camera 1)" stopped 12 s ago. The screens keep its last picture; it comes back by itself when the source returns.` A source never found shows `Source not found: "X" has not been seen on the network. The screens show nothing from it; ...` after `LiveSourceStatus.notFoundAfter` (5 s) of connecting (before that it is "Connecting", so a normal connect does not flash a warning). The wording differs for the two cases on purpose (lost has a last picture, not found has none). The bar ticks once a second only while a live item is not receiving. When the source returns the receiver goes back to `receiving` and the next frame is served; no operator action. Stall: tested in thread mode that lookups, `snapshot` and `close()` / `registry.closeAll()` return while the fake's thread is blocked.

## Item 6: operator interface

- Media tab bar: "Add live source…" (`media.bar.live`), shown only when `LiveSourceEntry.isShown`. `notBuilt` (every Release build without `--fake-live-source`) shows no entry at all; Debug builds and the launch flag `--fake-live-source` use the fake (two named sources, "FAKE (Camera 1)" and "FAKE (Slides)"); `runtimeMissing` shows the entry, and the sheet shows the message and the link text and cannot start the picker (unit-tested presentation; it cannot occur yet).
- Picker sheet (`LiveSourcePickerSheet`): a list of what the finder reports (each row a button, selects the name), a manual name field, Cancel / Add (default and cancel key equivalents, accessibility labels, no red). The finder starts when the sheet appears and stops when it goes away.
- Bin: a live tile shows a live icon, a state badge (Live, Lost, Not found, Connecting; "Live source" when nothing uses it) refreshed once a second, no duration; list rows say the state in the kind column; the drag label has the live icon. Menu: Set as background, Play in foreground, Add to playlist, Rename, Remove, collections: as for any item.
- Player strip: a live item shows a 46 by 26 picture of its newest frame (looked up four times a second while shown), its state or notice, and, only where the fake is in use, "Fake: drop" and "Fake: return" buttons so lost and returned can be seen by hand.
- Routing stays visible: a live item on a screen is a layer like any other (the tile tags "BACKGROUND" and "PLAYING", the Show dock, Screens). Speaker notes and stage layouts never reach an audience screen: the stage composer never takes media (unchanged).
- Wording: "live source" throughout; no NDI name.
- Not exercised: the views were compiled (Debug and Release) and the logic behind them is tested, but nothing was clicked.

## Item 7: seeing it

Not seen running. The capture tooling needs a library with a live item and the interface to add one; there is no scripted path for that, and I did not drive the interface. What was observed is the simulated path in unit tests only: numbered frames advancing on a thread, drop and return, a stall that does not block. Hands-on steps are below.

## Not verified

- The views and their layout (tile badge, player strip, picker sheet, message bar) were not looked at.
- A live frame has not been through the Metal texture resolver (`MediaFrameResolver`): the frame is BGRA, IOSurface-backed and Metal-compatible, which is what the resolver checks, but no GPU test draws a live frame.
- Real timing: the fake produces frames at its own rate on a thread; the cost of the registry lookup per frame at 1080p59.94 has not been measured, and nothing about real NDI timing (that needs the bridge and a second device).
- The "program package holds a live source" import was tested with the manifest as the exporter writes it; opening such a package in build 224 was not tried (it should refuse it as unreadable, because `"kind": "live"` does not decode).
- Whether the live strip's picture lookups (4 per second while the player shows a live item) are cheap enough was not measured.
- Swift 6 strict concurrency is clean in Debug and Release builds of the package and the app (the gate's builds), no data-race warning in the changed files.

## Files changed

Source: `Domain/LiveSource.swift` (new), `Domain/MediaAsset.swift`, `Domain/MediaLayers.swift`, `Domain/Scene.swift`; `MediaEngine/LiveSource/LiveSourceBoundary.swift` (new), `MediaEngine/LiveSource/FakeLiveSources.swift` (new), `MediaEngine/MediaRegistry.swift`, `MediaEngine/MediaThumbnailer.swift`; `Persistence/Schema.swift`, `Persistence/LibraryStore.swift`, `Persistence/LibraryStore+SYS015.swift`; `ProgramPackage/ProgramExporter.swift`, `ProgramSnapshot.swift`, `ProgramReader.swift`, `ProgramImporter.swift`; `OperatorCore/MediaModel+Live.swift` (new), `OperatorCore/LiveSourcePickerModel.swift` (new), `OperatorCore/MediaModel.swift`, `MediaModel+Marks.swift`, `MediaModel+Offline.swift`, `MediaPreviewModel.swift`, `HeaderChrome.swift`, `ShowRevision2.swift`, `ClearIcons.swift`; app: `App/Sources/LiveSourceSupport.swift` (new), `AppModel.swift`, `ContentView.swift`, `EditObjectVideos.swift`, `LibrarySidebar.swift`, `MediaBinPanel.swift`, `MediaDockView.swift`, `MediaMode.swift`, `MediaStrip.swift`, `MediaSupport.swift`, `SlideGridCell.swift`; `WORSHIPFLOW.xcodeproj/project.pbxproj` (regenerated by XcodeGen for the new files).
New tests: `Tests/DomainTests/MEDIA004a_LiveDomainTests.swift`, `Tests/MediaEngineTests/MEDIA004a_LiveSourceTests.swift`, `Tests/OperatorCoreTests/MEDIA004a_LiveModelTests.swift`, `Tests/PersistenceTests/MEDIA004a_MigrationTests.swift`, `Tests/ProgramPackageTests/MEDIA004a_PackageTests.swift` (49 tests).
Existing tests with a number changed: `SYS015_MigrationTests.swift`, `FIXW_MigrationBackupTests.swift` (see Item 1).

## Text for docs (not edited here)

- Change log: MEDIA-004a: live sources. A media item may be a live source (kind `live`; the source's name is its `path`), used wherever a video is (background, foreground, video object, a slide's own background) with the same Preview, Live, Blackout, Clear and Stop meaning, no sound and no marks; a lost source keeps its last picture on the screens and the operator is told its name and how long ago; migration v16 (no table change) makes older builds refuse the library; program packages carry a live source as its name; the interface to find and receive sources is one small boundary with a fake and a "not built" implementation (ADR-0010); a packaged build shows no live-source entry until the bridge exists.
- Known issues (unnumbered): (a) no real source can connect yet: the boundary is a fake (Debug, `--fake-live-source`) or "not built"; (b) a live source has no sound; (c) a live source in a video object, or as a slide's own background, shows no picture in Edit's poster-based preview or in the slide thumbnail (the screens draw it); (d) the status words (Live, Lost, Not found) in the bin are refreshed once a second only while a tile is on screen; (e) program package format stays 2, so build 224 refuses a package holding a live source as unreadable rather than as newer; (f) rolling back to a build older than this one needs the copy taken before v16 (as for v15); (g) the Media tab's live picture is looked up four times a second (not measured).
- Data dictionary: `mediaAsset.kind` may be `live` (from v16): `path` holds the source's name (verbatim, up to 256 characters), `bookmark`, `duration`, `pixelWidth`, `pixelHeight`, `markIn`, `markOut` are NULL; marks and markers are refused. Migration `v16`: no table or column change; it only makes older builds refuse the library. `program.json`: for `mediaAssets[].kind == "live"` and a slide background of kind `live`, `file` is the source's name, not a package path, and is not listed in `media`.
- Feature spec (`docs/features/MEDIA-004a-live-source-input.md`, text for the coordinator): Purpose: let the operator bring a network video source onto the screens like a video. Requirements: add by name from a picker or by typing; use as background, foreground, video object or a slide's own background; same show semantics as a video; no sound; no marks; a lost source holds its last frame and is reported with its name and how long ago; a source never found shows nothing and is reported after 5 s; nothing is open while nothing uses it; two uses share a receiver; a build that cannot connect offers no entry. Acceptance: Unit Tested with the fake and counters (see the tests above); Simulated: fake threads; not Hardware Verified (needs the bridge and a second device sending on the network).
- Hands-on entries: (1) Debug build or `--fake-live-source`, temporary `--library`, `--silent-audio`: Media tab, "Add live source…", the sheet lists "FAKE (Camera 1)" and "FAKE (Slides)"; pick one, Add: a tile with a live icon and the badge "Live source". (2) Click it: the player strip shows a small changing picture and "Receiving FAKE (Camera 1) · 320×180"; the badge reads "Live" once something uses it. (3) Take a slide live, double-click the tile (Background layer): the audience screen shows the changing colours behind the words; Foreground layer: over the words, Stop ends it. (4) With it on the screens press "Fake: drop": a message "Source lost: ... N s ago" appears in every mode, the screens keep the last colour, the badge reads "Lost"; "Fake: return": the colours move again and the message goes without a click. (5) Add a live source by typing a name nobody sends: after about 5 s "Source not found", nothing on the screens. (6) Blackout, Clear, Clear all, Clear background, Stop with a live background: as with a video. (7) Edit, Video button: the live item is offered as a video object; the real screens show it. (8) Export a program with a live background and import it into a library without it: the item arrives, "Source not found". (9) A Release build without the flag: no "Add live source…" button; an item imported from a package shows "Not found" (nothing can connect).

## Cleanup

Scratch folders (old-tree copy and the app build folders) and any DerivedData build `.app` made by this task were deleted. No app was run, no process started that is still running, no sound made; the owner's library, `/Applications/WorshipFlow.app` and the running app were not touched.
