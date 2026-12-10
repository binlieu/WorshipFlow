// MEDIA-004b: the fake NDI function table behind include/NDIBridgeTesting.h. It implements only the calls the bridge makes.
#include "NDIBridgeTesting.h"
#include "NDIBridgeInternal.h"

#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define MAX_SOURCES 16
#define MAX_QUEUE 64

typedef enum { ItemVideo, ItemAudio, ItemMetadata } ItemKind;

typedef struct Item {
    ItemKind kind;
    int width, height, stride, rateN, rateD;
    NDIBPixelKind pixel;
    NDIBFieldKind field;
    uint8_t *bytes;
} Item;

typedef struct FakeSource {
    char name[256];
    bool used;
    bool present;
    int connections;      // -1: automatic
    bool stalled;
    Item queue[MAX_QUEUE];
    int queued;
} FakeSource;

static pthread_mutex_t gFakeLock = PTHREAD_MUTEX_INITIALIZER;
static FakeSource gSources[MAX_SOURCES];
static long gVersion = 0;               // grows whenever the list of present sources changes
static long gCounters[11];
static char gLastReceiverSource[256];
static char gLastReceiverName[64];
static int gLastBandwidth = -1, gLastColor = -1;
static bool gLastFields = false;
static NDIlib_v6 gTable;
static bool gTableReady = false;

struct NDIlib_find_instance_type {
    long seenVersion;
    NDIlib_source_t list[MAX_SOURCES];
    char names[MAX_SOURCES][256];
    char urls[MAX_SOURCES][64];
};
struct NDIlib_recv_instance_type {
    char name[256];
};

static FakeSource *sourceLocked(const char *name, bool create) {
    for (int i = 0; i < MAX_SOURCES; i++) if (gSources[i].used && strcmp(gSources[i].name, name) == 0) return &gSources[i];
    if (!create) return NULL;
    for (int i = 0; i < MAX_SOURCES; i++) {
        if (!gSources[i].used) {
            memset(&gSources[i], 0, sizeof gSources[i]);
            gSources[i].used = true;
            gSources[i].connections = -1;
            strlcpy(gSources[i].name, name, sizeof gSources[i].name);
            return &gSources[i];
        }
    }
    return NULL;
}

static void clearQueueLocked(FakeSource *s) {
    for (int i = 0; i < s->queued; i++) free(s->queue[i].bytes);
    s->queued = 0;
}

static void sleepMs(long ms) {
    struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
    nanosleep(&ts, NULL);
}

// MARK: The fake library

static bool fakeInitialize(void) { pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterInitializeCalls]++; pthread_mutex_unlock(&gFakeLock); return true; }
static void fakeDestroy(void) {}
static const char *fakeVersion(void) { return "NDI SDK FAKE 0.0.0 6.4.0.0"; }
static bool fakeSupportedCPU(void) { return true; }

static NDIlib_find_instance_t fakeFindCreate(const NDIlib_find_create_t *settings) {
    (void)settings;
    NDIlib_find_instance_t f = calloc(1, sizeof *f);
    f->seenVersion = -1;
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterFindersCreated]++; pthread_mutex_unlock(&gFakeLock);
    return f;
}
static void fakeFindDestroy(NDIlib_find_instance_t f) {
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterFindersDestroyed]++; pthread_mutex_unlock(&gFakeLock);
    free(f);
}
static bool fakeFindWait(NDIlib_find_instance_t f, uint32_t timeoutMs) {
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterFindWaitCalls]++; pthread_mutex_unlock(&gFakeLock);
    uint32_t waited = 0;
    for (;;) {
        pthread_mutex_lock(&gFakeLock);
        bool changed = f->seenVersion != gVersion && f->seenVersion != -1;
        if (f->seenVersion == -1) f->seenVersion = 0;
        pthread_mutex_unlock(&gFakeLock);
        if (changed) return true;
        if (waited >= timeoutMs) return false;
        sleepMs(2);
        waited += 2;
    }
}
static const NDIlib_source_t *fakeFindCurrent(NDIlib_find_instance_t f, uint32_t *count) {
    pthread_mutex_lock(&gFakeLock);
    uint32_t n = 0;
    for (int i = 0; i < MAX_SOURCES; i++) {
        if (gSources[i].used && gSources[i].present) {
            strlcpy(f->names[n], gSources[i].name, sizeof f->names[n]);
            strlcpy(f->urls[n], "127.0.0.1:5961", sizeof f->urls[n]);
            f->list[n].p_ndi_name = f->names[n];
            f->list[n].p_url_address = f->urls[n];
            n++;
        }
    }
    f->seenVersion = gVersion;
    pthread_mutex_unlock(&gFakeLock);
    *count = n;
    return f->list;
}

static NDIlib_recv_instance_t fakeRecvCreate(const NDIlib_recv_create_v3_t *settings) {
    NDIlib_recv_instance_t r = calloc(1, sizeof *r);
    strlcpy(r->name, settings->source_to_connect_to.p_ndi_name ? settings->source_to_connect_to.p_ndi_name : "", sizeof r->name);
    pthread_mutex_lock(&gFakeLock);
    gCounters[NDIBFakeCounterReceiversCreated]++;
    strlcpy(gLastReceiverSource, r->name, sizeof gLastReceiverSource);
    strlcpy(gLastReceiverName, settings->p_ndi_recv_name ? settings->p_ndi_recv_name : "", sizeof gLastReceiverName);
    gLastBandwidth = (int)settings->bandwidth;
    gLastColor = (int)settings->color_format;
    gLastFields = settings->allow_video_fields;
    pthread_mutex_unlock(&gFakeLock);
    return r;
}
static void fakeRecvDestroy(NDIlib_recv_instance_t r) {
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterReceiversDestroyed]++; pthread_mutex_unlock(&gFakeLock);
    free(r);
}
static NDIlib_frame_type_e fakeRecvCapture(NDIlib_recv_instance_t r, NDIlib_video_frame_v2_t *video, NDIlib_audio_frame_v2_t *audio,
                                           NDIlib_metadata_frame_t *metadata, uint32_t timeoutMs) {
    (void)audio; (void)metadata;
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterCaptureCalls]++; pthread_mutex_unlock(&gFakeLock);
    uint32_t waited = 0;
    for (;;) {
        pthread_mutex_lock(&gFakeLock);
        FakeSource *s = sourceLocked(r->name, false);
        if (s != NULL && s->stalled) {
            pthread_mutex_unlock(&gFakeLock);
            for (int i = 0; i < 300; i++) {                 // up to 3 s, whatever the timeout
                sleepMs(10);
                pthread_mutex_lock(&gFakeLock);
                bool still = s->stalled;
                pthread_mutex_unlock(&gFakeLock);
                if (!still) break;
            }
            return NDIlib_frame_type_none;
        }
        if (s != NULL && s->present && s->queued > 0) {
            Item item = s->queue[0];
            memmove(&s->queue[0], &s->queue[1], (size_t)(s->queued - 1) * sizeof(Item));
            s->queued--;
            if (item.kind == ItemVideo) {
                gCounters[NDIBFakeCounterVideoDelivered]++;
                video->xres = item.width;
                video->yres = item.height;
                video->FourCC = item.pixel == NDIBPixelKindBGRA ? NDIlib_FourCC_video_type_BGRA
                              : item.pixel == NDIBPixelKindBGRX ? NDIlib_FourCC_video_type_BGRX : NDIlib_FourCC_video_type_UYVY;
                video->frame_rate_N = item.rateN;
                video->frame_rate_D = item.rateD;
                video->frame_format_type = item.field == NDIBFieldKindProgressive ? NDIlib_frame_format_type_progressive
                                         : item.field == NDIBFieldKindInterleaved ? NDIlib_frame_format_type_interleaved
                                         : NDIlib_frame_format_type_field_0;
                video->p_data = item.bytes;
                video->line_stride_in_bytes = item.stride;
                pthread_mutex_unlock(&gFakeLock);
                return NDIlib_frame_type_video;
            }
            free(item.bytes);
            pthread_mutex_unlock(&gFakeLock);
            return item.kind == ItemAudio ? NDIlib_frame_type_audio : NDIlib_frame_type_metadata;
        }
        pthread_mutex_unlock(&gFakeLock);
        if (waited >= timeoutMs) return NDIlib_frame_type_none;
        sleepMs(1);
        waited += 1;
    }
}
static void fakeFreeVideo(NDIlib_recv_instance_t r, const NDIlib_video_frame_v2_t *video) {
    (void)r;
    free(video->p_data);
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterVideoFreed]++; pthread_mutex_unlock(&gFakeLock);
}
static void fakeFreeAudio(NDIlib_recv_instance_t r, const NDIlib_audio_frame_v2_t *audio) {
    (void)r; (void)audio;
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterAudioFreed]++; pthread_mutex_unlock(&gFakeLock);
}
static void fakeFreeMetadata(NDIlib_recv_instance_t r, const NDIlib_metadata_frame_t *metadata) {
    (void)r; (void)metadata;
    pthread_mutex_lock(&gFakeLock); gCounters[NDIBFakeCounterMetadataFreed]++; pthread_mutex_unlock(&gFakeLock);
}
static int fakeConnections(NDIlib_recv_instance_t r) {
    pthread_mutex_lock(&gFakeLock);
    FakeSource *s = sourceLocked(r->name, false);
    int n = 0;
    if (s != NULL) n = s->connections >= 0 ? s->connections : (s->present ? 1 : 0);
    pthread_mutex_unlock(&gFakeLock);
    return n;
}

static void buildTable(void) {
    if (gTableReady) return;
    memset(&gTable, 0, sizeof gTable);
    gTable.initialize = fakeInitialize;
    gTable.destroy = fakeDestroy;
    gTable.version = fakeVersion;
    gTable.is_supported_CPU = fakeSupportedCPU;
    gTable.find_create_v2 = fakeFindCreate;
    gTable.find_destroy = fakeFindDestroy;
    gTable.find_wait_for_sources = fakeFindWait;
    gTable.find_get_current_sources = fakeFindCurrent;
    gTable.recv_create_v3 = fakeRecvCreate;
    gTable.recv_destroy = fakeRecvDestroy;
    gTable.recv_capture_v2 = fakeRecvCapture;
    gTable.recv_free_video_v2 = fakeFreeVideo;
    gTable.recv_free_audio_v2 = fakeFreeAudio;
    gTable.recv_free_metadata = fakeFreeMetadata;
    gTable.recv_get_no_connections = fakeConnections;
    gTableReady = true;
}

// MARK: Control

void NDIBFakeReset(void) {
    pthread_mutex_lock(&gFakeLock);
    for (int i = 0; i < MAX_SOURCES; i++) { clearQueueLocked(&gSources[i]); }
    memset(gSources, 0, sizeof gSources);
    memset(gCounters, 0, sizeof gCounters);
    gVersion = 0;
    gLastReceiverSource[0] = 0;
    gLastReceiverName[0] = 0;
    gLastBandwidth = gLastColor = -1;
    gLastFields = false;
    pthread_mutex_unlock(&gFakeLock);
}

void NDIBFakeInstall(void) {
    NDIBFakeReset();
    pthread_mutex_lock(&gFakeLock); buildTable(); pthread_mutex_unlock(&gFakeLock);
    NDIBInstallTable(&gTable);
}

void NDIBFakeUninstall(void) { NDIBInstallTable(NULL); }

void NDIBFakeSetSource(const char *name, bool present) {
    pthread_mutex_lock(&gFakeLock);
    FakeSource *s = sourceLocked(name, true);
    if (s != NULL && s->present != present) { s->present = present; gVersion++; }
    pthread_mutex_unlock(&gFakeLock);
}

void NDIBFakeSetConnections(const char *name, int count) {
    pthread_mutex_lock(&gFakeLock);
    FakeSource *s = sourceLocked(name, true);
    if (s != NULL) s->connections = count;
    pthread_mutex_unlock(&gFakeLock);
}

static void pushLocked(const char *name, Item item) {
    FakeSource *s = sourceLocked(name, true);
    if (s == NULL || s->queued >= MAX_QUEUE) { free(item.bytes); return; }
    s->queue[s->queued++] = item;
}

void NDIBFakePushVideo(const char *name, int width, int height, int lineStride, NDIBPixelKind kind, const uint8_t *bytes,
                       int frameRateN, int frameRateD, NDIBFieldKind fieldKind) {
    Item item;
    memset(&item, 0, sizeof item);
    item.kind = ItemVideo;
    item.width = width; item.height = height; item.stride = lineStride; item.pixel = kind;
    item.rateN = frameRateN; item.rateD = frameRateD; item.field = fieldKind;
    size_t size = (size_t)(lineStride > 0 ? lineStride : width * 4) * (size_t)(height > 0 ? height : 1);
    item.bytes = malloc(size);
    if (item.bytes != NULL && bytes != NULL) memcpy(item.bytes, bytes, size);
    pthread_mutex_lock(&gFakeLock); pushLocked(name, item); pthread_mutex_unlock(&gFakeLock);
}

void NDIBFakePushAudio(const char *name) {
    Item item; memset(&item, 0, sizeof item); item.kind = ItemAudio;
    pthread_mutex_lock(&gFakeLock); pushLocked(name, item); pthread_mutex_unlock(&gFakeLock);
}

void NDIBFakePushMetadata(const char *name) {
    Item item; memset(&item, 0, sizeof item); item.kind = ItemMetadata;
    pthread_mutex_lock(&gFakeLock); pushLocked(name, item); pthread_mutex_unlock(&gFakeLock);
}

void NDIBFakeSetStall(const char *name, bool stalled) {
    pthread_mutex_lock(&gFakeLock);
    FakeSource *s = sourceLocked(name, true);
    if (s != NULL) s->stalled = stalled;
    pthread_mutex_unlock(&gFakeLock);
}

long NDIBFakeCount(NDIBFakeCounter counter) {
    pthread_mutex_lock(&gFakeLock);
    long n = (counter >= 0 && counter < 11) ? gCounters[counter] : 0;
    pthread_mutex_unlock(&gFakeLock);
    return n;
}
const char *NDIBFakeLastReceiverSource(void) { return gLastReceiverSource; }
const char *NDIBFakeLastReceiverName(void) { return gLastReceiverName; }
int NDIBFakeLastReceiverBandwidth(void) { return gLastBandwidth; }
int NDIBFakeLastReceiverColorFormat(void) { return gLastColor; }
bool NDIBFakeLastReceiverAllowedFields(void) { return gLastFields; }
