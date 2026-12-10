// MEDIA-004b: a fake NDI runtime behind the same bridge, for tests and for a machine with no NDI runtime. It is not a mock of the bridge: the
// real bridge code (NDIBridge.c) runs unchanged on top of a fake function table, so the loading checks, the finder and the receiver calls are the
// ones that run with the real library. Sources, frames, connection counts and stalls are set from here. Not for production use.
#ifndef NDIBridgeTesting_h
#define NDIBridgeTesting_h

#include "NDIBridge.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Makes the bridge use the fake runtime (and forgets any earlier load result). Only while no finder or receiver exists.
void NDIBFakeInstall(void);
/// Back to loading the real runtime.
void NDIBFakeUninstall(void);
/// Clears sources, frames and counters of the fake.
void NDIBFakeReset(void);

/// Puts a sender on the pretend network (or takes it away). A present sender has one connection per receiver unless `NDIBFakeSetConnections` says otherwise.
void NDIBFakeSetSource(const char *name, bool present);
/// Overrides the connection count the receivers of this source see; -1 returns to "1 when present, 0 when not".
void NDIBFakeSetConnections(const char *name, int count);
/// Queues one video frame for receivers of the source (copied; `bytes` holds `lineStride * height` bytes). At most 64 are kept.
void NDIBFakePushVideo(const char *name, int width, int height, int lineStride, NDIBPixelKind kind, const uint8_t *bytes,
                       int frameRateN, int frameRateD, NDIBFieldKind fieldKind);
/// Queues an audio frame, and a metadata frame (both must be freed by the receiver, and are counted when they are).
void NDIBFakePushAudio(const char *name);
void NDIBFakePushMetadata(const char *name);
/// While set, a capture on this source does not return for up to 3 seconds, whatever timeout it was given: a library call that hangs.
void NDIBFakeSetStall(const char *name, bool stalled);

typedef enum NDIBFakeCounter {
    NDIBFakeCounterFindersCreated = 0,
    NDIBFakeCounterFindersDestroyed = 1,
    NDIBFakeCounterReceiversCreated = 2,
    NDIBFakeCounterReceiversDestroyed = 3,
    NDIBFakeCounterVideoDelivered = 4,
    NDIBFakeCounterVideoFreed = 5,
    NDIBFakeCounterAudioFreed = 6,
    NDIBFakeCounterMetadataFreed = 7,
    NDIBFakeCounterInitializeCalls = 8,
    NDIBFakeCounterFindWaitCalls = 9,
    NDIBFakeCounterCaptureCalls = 10,
} NDIBFakeCounter;
long NDIBFakeCount(NDIBFakeCounter counter);
/// The name the most recent receiver was created for, and the receiver name it announced ("" before any).
const char *NDIBFakeLastReceiverSource(void);
const char *NDIBFakeLastReceiverName(void);
/// The settings of the most recent receiver, as the bridge asked for them.
int NDIBFakeLastReceiverBandwidth(void);
int NDIBFakeLastReceiverColorFormat(void);
bool NDIBFakeLastReceiverAllowedFields(void);

#ifdef __cplusplus
}
#endif

#endif /* NDIBridgeTesting_h */
