# OUT-007 / MEDIA-004a: NDI output and input, plan for the next version

Status: input started 2026-12-10 (owner: "we can start with NDI input first, output later"); order is now MEDIA-004a (input, against a fake: `AI/specs/MEDIA-004a-live-source-input.md`), then the bridge once the SDK licence is read, then output (steps 1 and 2 below), sound last. Decisions are in ADR-0010. Decided by the owner on 2026-11-28: "Let do NDI in next version". Nothing here is built. This is a plan, not a delegation brief: each step gets its own brief when it starts.

NDI® is a registered trademark of Vizrt NDI AB (https://ndi.video).

## What was found (2026-11-28)

In the code:

- `Domain/OutputRouting.swift`: `OutputDestination` has `.display`, `.window`, `.sdi`; it is stored as Codable text in `screenProfile.destination`, so a new case needs no column. A build that does not know the case cannot decode the profile (ADR-0009 covers downgrade).
- `OutputEngine/SDIOutput.swift` renders a screen off-screen to `.bgra8Unorm` at the video mode's size and reads it back to memory as premultiplied BGRA with alpha (`SDIFrame`); `SDIRenderAhead.swift` feeds a bounded queue from its own thread. The SDI path is paced by the card's clock; NDI has none.
- `OutputEngine/MediaFrames.swift`: `MediaFrameSource` returns the latest BGRA `CVPixelBuffer` for a layer or a video object, looked up on the render thread. No live input is wired to the compositor today (ADR-0005 #9 and MEDIA-004 plan capture devices as a media kind). `MediaKind` is a string: `image`, `video`, `audio`.
- Sound: video clips play through `AVPlayer` straight to the system device (no PCM tap); `AudioCuePlayer` has an engine tap used only for metering. The SDI path carries no sound.
- The app is not sandboxed; hardened runtime with `disable-library-validation` already set (for the DeckLink driver). `Info.plist` has no local-network or Bonjour keys.
- `docs/MASTER-SPEC.md`: SCRN-12 (NDI output, Phase 2, gated on the licence, verified by an NDI monitor on a second device, with alpha), ARCH-13, HW-04, UNV-05 (bundling terms unread), OPEN-11.

From NDI's documentation pages (the SDK licence agreement itself was not read):

- The SDK is royalty-free under its terms. The headers may be distributed with open-source projects under the MIT licence. Loading the installed runtime at run time is the pattern described for open-source projects; on macOS the runtime installs to `/usr/local/lib`.
- Shipping the library inside an app needs the app's own licence to cover the SDK licence's requirements, and the third-party notices file. Not chosen here.
- Required: "NDI®" with the mark on first use, the trademark line, a link to ndi.video where NDI is chosen and in About. "NDI" in a product name needs NDI's agreement.
- BGRA and RGBA frames are straight alpha, not premultiplied; UYVY or UYVA are the fast formats. A frame rate is a fraction (60000/1001). Asynchronous send keeps the buffer until the next send: alternate two buffers.
- Receive: `NDIlib_find` for discovery, `NDIlib_framesync` for a render loop (returns at once, may repeat a frame), `_ndi._tcp` under Bonjour services.
- Not confirmed: arm64 status of the library, minimum macOS, whether the download asks for contact details, the cost of 1080p59.94.

## Decisions proposed (to be recorded in ADR-0010 when work starts)

1. The NDI library is not bundled and not committed. The app loads the runtime the user installed; if it is absent, NDI destinations and sources show an actionable message with the download link and everything else works.
2. The SDK headers sit unmodified in a bridge target (`NDIC`), as the DeckLink headers do, with a fake for tests. Normal builds and tests need no runtime and no network.
3. The schema version rises so that a build that does not know an NDI destination or a live source refuses the library cleanly.
4. A transparent graphic is one NDI source with alpha, not two.

## Steps

1. **OUT-007a, NDI output, video only.** A destination "NDI" with a source name on a screen. Its own pacing at the screen's rate on its own thread, bounded queue, late and dropped frames logged. Premultiplied to straight alpha: test-first. Fake bridge. Screens UI shows the destination and the mapping.
2. **OUT-007b, status and faults.** Runtime missing, name in use, receivers connected, drops; losing the network never freezes the show.
3. **MEDIA-004a, NDI input.** Discovery and a picker; a live source usable as background, foreground or a video object through `MediaFrameSource`; source lost is reported and the operator keeps control. Input is never shown on a screen the operator did not map.
4. **OUT-007c, sound.** Program sound over NDI needs a PCM path that video clips do not have today; input sound has the same dependency. Last.

## Before work starts

- The owner's yes to download the NDI SDK (headers and licence text); the licence agreement is read and its terms recorded in ADR-0010 before any header is committed.
- The NDI runtime or NDI Tools installed on the Mac by the owner.
- The Local Network permission question is answered by the owner at first use.

## Verification

With the fake bridge: Unit Tested and Simulated only. A second device on the network showing the picture, including a transparent graphic, is needed before anything is called verified. Performance at 1080p59.94 is measured, not assumed (KI-007 is still open).
