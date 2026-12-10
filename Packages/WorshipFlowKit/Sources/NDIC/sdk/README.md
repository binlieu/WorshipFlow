# NDI SDK 6.4.0.2: vendored header files (headers only)

NDI® is a registered trademark of Vizrt NDI AB (https://ndi.video).

These `Processing.NDI.*.h` files are copied **unmodified** from the `include` folder of the NDI SDK for Apple, version 6.4.0.2 (the `Version.txt` of that SDK reads `NDI 2026-11-17 git-f9a2905b9 v6.4.0.2`). They are the files `Processing.NDI.Lib.h` includes, and nothing more.

Each file carries its own MIT licence text at the top, which says it applies to that file only and not to the SDK as a whole. That text must stay intact. The NDI SDK licence agreement and `docs/adr/0010-ndi-runtime-and-live-sources.md` give the rest: the headers may be committed to an open-source project and used with dynamic loading; nothing else of the SDK may be.

**Nothing else of the SDK is here and nothing else may be added:** no NDI library (`libndi.dylib`), no SDK manual, no example source, no logo file. WorshipFlow never links the library and never bundles it; it loads the runtime the user installed with `dlopen` (see `NDIBridge.c`).

Do not edit these files.
