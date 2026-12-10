# ADR-0010: NDI through the user's installed runtime, and live sources as a media kind

Status: Accepted, 2026-12-10 (MEDIA-004a). The owner, who is the licensee, accepted decision 6 and the way of meeting the licence on 2026-12-10 ("Accept"), after the NDI SDK licence agreement (SDK 6.4.0.2) was read and summarised below. The headers are committed with the bridge task, not before.

NDI® is a registered trademark of Vizrt NDI AB (https://ndi.video).

## Context

The owner asked for NDI input and output (2026-11-28) and chose input first (2026-12-10). The repository is public under Apache 2.0 and the app is given out as an ad-hoc signed zip. `docs/MASTER-SPEC.md` gates NDI on its licence (SCRN-12, UNV-05). What the code offers and what NDI's documentation says is in `AI/specs/OUT-007-ndi-plan.md`.

## Decisions

1. **The NDI library is never bundled and never committed.** The app loads the runtime the user installed (on macOS under `/usr/local/lib`). If it is absent, NDI sources and destinations say so with the download link, and everything else works. This is the pattern NDI's documentation describes for open-source projects, and it keeps the app's own licence free of the SDK's redistribution terms.
2. **A live source is a media kind.** `MediaKind` gains `live`; a live source is a library media item that names a network source, so it goes where a video goes (background, foreground, video object) through the layers and rules that exist, with the same Preview, Live, Blackout, Clear and Stop meaning. No second routing path.
3. **Frames reach the compositor through the existing `MediaFrameSource` lookup.** A receiver thread keeps the latest frame; the render thread only looks it up. Nothing queues without bound: a newer frame replaces an older one.
4. **One boundary for live input, with a fake.** A small Swift interface (find sources, receive one) sits between the app and the NDI bridge. Tests and normal builds use the fake; they need no runtime and no network. The interface is NDI-shaped on purpose: it is a hardware boundary with one real implementation, not a plugin system.
5. **Schema v16, a one-way step.** A build that does not know `live` cannot decode such a media item, so the migration history gains a step (no table or column changes) and older builds refuse the library through the existing newer-library guard, as with v15 (ADR-0009). The pre-migration copy is taken as ADR-0009 decision 4 says.
6. **The SDK headers in a bridge target.** NDI's documentation says the headers may be distributed with open-source projects under the MIT licence. They go, unmodified, into an `NDIC` target (as the DeckLink headers sit in `DeckLinkC`) only after the licence agreement has been read and its terms recorded here, together with the naming and attribution rules ("NDI®" with the mark, the trademark line, a link to ndi.video where NDI is chosen and in About).

## What the licence agreement says (read 2026-12-10, SDK 6.4.0.2; a summary, not legal advice)

- The owner is the licensee (he filled in NDI's form). The licence is royalty-free for products that run on general-purpose computers; appliances, locked cloud services and embedded devices need a commercial agreement. A macOS desktop app is inside the grant.
- "Unless otherwise stated in the SDK, no files within the SDK ... may be distributed." The SDK is otherwise confidential. The header files state in their own text that the MIT licence applies to each header file (and to it only), so the headers may be committed; the library, the documentation and the examples may not.
- The library is a universal binary (x86_64 and arm64) with a minimum macOS of 13.0.
- Section 3d: any distribution of the product must be under licence terms that prohibit modifying, reverse engineering or circumventing the SDK and NDI's protocols, keep NDI's notices, disclaim warranties and liability on NDI's behalf, follow United States export law, and carry NDI's copyright notice. Apache 2.0 alone does not say these things, so the product needs an added notice for its NDI function. This applies whether or not the library is bundled.
- The product must use the latest SDK available when it is developed or distributed and stay interoperable with other NDI products.
- NDI's marks may be used only to say the product is compatible with NDI, always marked as NDI's trademarks, never suggesting sponsorship; not in the product's name.
- NDI may test the product and may end the licence with 30 days' notice; on termination SDK materials are deleted. Swedish law governs.
- The SDK manual (chapters 3, 4, 6 and 12.3, read 2026-12-10) confirms: open-source projects may include the header files under the MIT licence and use dynamic loading; the visual identification rules still apply (a link to ndi.video where NDI is selected, on the web site and in the documentation; "NDI®" on first use with "NDI® is a registered trademark of Vizrt NDI AB" near it and in the About box); NDI Tools may not be distributed, only linked (https://ndi.video/tools/); on macOS the runtime installs to `/usr/local/lib`; Bonjour service `_ndi._tcp.` is needed for discovery; settings live in `$HOME/.ndi/ndi-config.v1.json`; NDI asks to be told about applications that use it.

How it is met (accepted by the owner): headers only in `NDIC`; the runtime loaded from the user's install; `NOTICE-NDI.md` in the repository (added 2026-12-10) and, with the bridge, in the app's About, which carries the section 3d terms for the NDI function, NDI's copyright and trademark lines and the link to ndi.video; "NDI®" used only as "works with".

## Consequences

Until decision 6 is done the app has live sources only through the fake, in debug builds; a packaged build shows no live-source entry, because one that could never connect would be a false promise. A lost source holds its last frame and tells the operator (the screens are not blanked mid-service; the operator decides). Sound from a live source waits for a program-audio path that video clips do not have today. Verification with the fake is Unit Tested and Simulated only; a second device sending NDI on the network is needed before input is called verified.
