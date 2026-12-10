// MEDIA-004b: the plain C interface of the NDI bridge (ADR-0010). No NDI type appears here. The NDI runtime is never linked: `NDIBRuntimeStatus`
// loads it with dlopen (first /usr/local/lib/libndi.dylib, where a user's runtime installs, then the SDK's own folder on a development Mac) and
// takes the function table from the single documented entry point `NDIlib_v6_load`. When the library is absent, unreadable or too old every call
// below fails safely (NULL, false, 0) and the status says why. The headers under sdk/ are the NDI SDK's own, unmodified (MIT per file).
//
// Threading: the finder and the receiver are each used from ONE thread (their own); load/status/initialize may be called from any thread. A call
// into the library can block (a finder wait, a capture); both take a timeout so the caller's thread can always come back.
#ifndef NDIBridge_h
#define NDIBridge_h

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// MARK: Loading the runtime

typedef enum NDIBLoadStatus {
    /// The library is loaded, is NDI 6, supports this CPU. The finder and receiver work.
    NDIBLoadStatusOK = 0,
    /// No library file at any of the search paths.
    NDIBLoadStatusMissing = 1,
    /// A file exists but could not be loaded (not a library for this Mac, damaged, refused by the system).
    NDIBLoadStatusUnreadable = 2,
    /// Loaded, but it is not NDI 6 (the entry point `NDIlib_v6_load` is absent or gives no function table).
    NDIBLoadStatusTooOld = 3,
    /// Loaded, but it reports that this CPU is not supported.
    NDIBLoadStatusUnsupportedCPU = 4,
} NDIBLoadStatus;

/// Loads the runtime the first time it is called (a few file checks and a dlopen; no network, no thread), then answers the same for the life of the process.
NDIBLoadStatus NDIBRuntimeStatus(void);
/// The path the loaded library came from ("" until loaded OK) and the library's own version text ("" until loaded OK).
const char *NDIBRuntimePath(void);
const char *NDIBRuntimeVersion(void);
/// The download address NDI's header defines for the redistributable (NDILIB_REDIST_URL) and NDI's page for the runtime and tools.
const char *NDIBRedistributableURL(void);
const char *NDIBToolsURL(void);

/// Uncached, for tests of the search rule: tries each path in order, as `NDIBRuntimeStatus` does with its own list, in a private handle that touches
/// no global state.
NDIBLoadStatus NDIBProbePaths(const char *const *paths, int count);

/// Starts the library (NDIlib_initialize), once. False when the runtime is not loaded or refuses to start. Called by the finder and receiver
/// creation; the library does nothing until then.
bool NDIBRuntimeInitialize(void);

// MARK: Finder

typedef struct NDIBFinder NDIBFinder;
/// A finder that includes sources on this Mac. NULL when the runtime is not usable. The finder is not looking at anything until created and stops
/// when destroyed.
NDIBFinder *NDIBFinderCreate(void);
/// Waits up to `timeoutMs` for the list of sources to change. True when it changed.
bool NDIBFinderWait(NDIBFinder *finder, uint32_t timeoutMs);
/// Copies the current list out of the library. Returns the count; the strings below are valid until the next Refresh or Destroy.
uint32_t NDIBFinderRefresh(NDIBFinder *finder);
const char *NDIBFinderSourceName(const NDIBFinder *finder, uint32_t index);
const char *NDIBFinderSourceURL(const NDIBFinder *finder, uint32_t index);
void NDIBFinderDestroy(NDIBFinder *finder);

// MARK: Receiver

typedef struct NDIBReceiver NDIBReceiver;

typedef enum NDIBPixelKind {
    /// A format this bridge did not ask for (the frame is not delivered).
    NDIBPixelKindOther = 0,
    /// Blue, green, red, alpha: straight (not premultiplied) alpha.
    NDIBPixelKindBGRA = 1,
    /// Blue, green, red and a fourth byte that is 255: an opaque picture.
    NDIBPixelKindBGRX = 2,
} NDIBPixelKind;

typedef enum NDIBFieldKind {
    NDIBFieldKindProgressive = 0,
    /// Two fields woven into one frame.
    NDIBFieldKindInterleaved = 1,
    /// A single field (half the lines).
    NDIBFieldKindField = 2,
} NDIBFieldKind;

/// One video frame still owned by the library: valid until `NDIBReceiverReleaseVideo`.
typedef struct NDIBVideoFrame {
    int width;
    int height;
    /// Bytes from one line to the next; never smaller than 4 * width.
    int lineStride;
    const uint8_t *data;
    NDIBPixelKind pixelKind;
    int frameRateN;
    int frameRateD;
    NDIBFieldKind fieldKind;
    /// 0 means square pixels.
    float pictureAspectRatio;
} NDIBVideoFrame;

typedef enum NDIBCaptureResult {
    /// Nothing arrived within the timeout.
    NDIBCaptureNone = 0,
    /// A video frame (the caller must call `NDIBReceiverReleaseVideo`).
    NDIBCaptureVideo = 1,
    /// Audio, metadata, a status or a source change: already freed, nothing to do. The connection is alive.
    NDIBCaptureIgnored = 2,
    /// The library reported an error, or a video frame that cannot be shown (empty, huge, a pixel format not asked for): already freed.
    NDIBCaptureError = 3,
} NDIBCaptureResult;

/// A receiver named "WorshipFlow" for the named source, at the highest bandwidth, BGRX/BGRA, whole frames (no separate fields). The source need not
/// exist yet: the library keeps looking. NULL when the runtime is not usable.
NDIBReceiver *NDIBReceiverCreate(const char *sourceName);
/// Waits up to `timeoutMs` for something. On `NDIBCaptureVideo` fills `outVideo`.
NDIBCaptureResult NDIBReceiverCapture(NDIBReceiver *receiver, uint32_t timeoutMs, NDIBVideoFrame *outVideo);
/// Gives the frame from the last capture back to the library.
void NDIBReceiverReleaseVideo(NDIBReceiver *receiver);
/// How many senders this receiver is connected to right now (0 when the source is away).
int NDIBReceiverConnections(NDIBReceiver *receiver);
void NDIBReceiverDestroy(NDIBReceiver *receiver);

#ifdef __cplusplus
}
#endif

#endif /* NDIBridge_h */
