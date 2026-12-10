# MEDIA-004a: live sources (NDI® input), up to the bridge

NDI® is a registered trademark of Vizrt NDI AB (https://ndi.video). Decisions: ADR-0010. Brief: `AI/specs/MEDIA-004a-live-source-input.md`. Report: `AI/reports/MEDIA-004a-report.md`.

## Purpose

 let the operator bring a network video source onto the screens like a video.

## Requirements

 add by name from a picker or by typing; use as background, foreground, video object or a slide's own background; same show semantics as a video; no sound; no marks; a lost source holds its last frame and is reported with its name and how long ago; a source never found shows nothing and is reported after 5 s; nothing is open while nothing uses it; two uses share a receiver; a build that cannot connect offers no entry.

## Verification

 Unit Tested with the fake and counters (see the tests above); Simulated: fake threads; not Hardware Verified (needs the bridge and a second device sending on the network).

Status: Implemented, Unit Tested, Simulated (fake source). Not seen running in the app. Not Hardware Verified.
