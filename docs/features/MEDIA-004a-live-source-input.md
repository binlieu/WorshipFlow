# MEDIA-004a: live sources (NDI® input), up to the bridge

NDI® is a registered trademark of Vizrt NDI AB (https://ndi.video). Decisions: ADR-0010. Brief: `AI/specs/MEDIA-004a-live-source-input.md`. Report: `AI/reports/MEDIA-004a-report.md`.

## Purpose

 let the operator bring a network video source onto the screens like a video.

## Requirements

 add by name from a picker or by typing; use as background, foreground, video object or a slide's own background; same show semantics as a video; no sound; no marks; a lost source holds its last frame and is reported with its name and how long ago; a source never found shows nothing and is reported after 5 s; nothing is open while nothing uses it; two uses share a receiver; a build that cannot connect offers no entry.

## Verification

 Unit Tested with the fake and counters (see the tests above); Simulated: fake threads; not Hardware Verified (needs the bridge and a second device sending on the network).



## MEDIA-004b: the bridge

Brief: `AI/specs/MEDIA-004b-ndi-bridge.md`. Report: `AI/reports/MEDIA-004b-report.md`.

- `NDIC` holds 17 unmodified SDK header files (MIT per file) and a C bridge that loads the user's NDI runtime with `dlopen`: `/usr/local/lib/libndi.dylib`, then `/Library/NDI SDK for Apple/lib/macOS/libndi.dylib`. Nothing links against it; the library is never in the repository or the app. Missing, unreadable or too old gives a message with NDI's download link; nothing else is affected. Availability is read once at launch.
- Finder and receiver each on their own thread; `close` returns at once; a hung library call holds only its own thread. States: connecting, receiving, lost (a connected sender silent for 5 s is shown as lost until its next frame).
- One copy per frame into a pooled BGRA pixel buffer; straight alpha is premultiplied; stride respected. Interlaced and non-square-pixel frames are shown as given. Video only.
- The picker and About carry "NDI®", the trademark line and the link; About shows `NOTICE-NDI.md`. `Info.plist` has the local-network sentence and `_ndi._tcp.`.

## Status

Implemented, Unit Tested, Simulated (fake library), and seen on one Mac as a loop-back with the SDK's sender example (numbers in KI-296). Not Hardware Verified: no second device on a network yet.
