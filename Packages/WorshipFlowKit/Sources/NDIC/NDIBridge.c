// MEDIA-004b: the NDI bridge. Loads the NDI runtime the user installed with dlopen (never linked, never bundled; ADR-0010), takes the function table
// from the documented entry point, and wraps the few calls the finder and receiver need behind the plain interface in include/NDIBridge.h.
// Only the SDK's own unmodified headers (sdk/) are used; nothing here depends on how the library works inside.
#include "NDIBridge.h"
#include "NDIBridgeInternal.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Where a user's runtime installs, then where the SDK sits on a development Mac. Order matters: the user's runtime wins.
static const char *const kSearchPaths[] = {
    "/usr/local/lib/libndi.dylib",
    "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
};
#define SEARCH_PATH_COUNT ((int)(sizeof(kSearchPaths) / sizeof(kSearchPaths[0])))

// What the receiver may ask the library to hand over: nothing larger than this (a corrupt size must not become an allocation elsewhere).
#define MAX_FRAME_DIMENSION 16384

static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static bool gLoaded = false;
static NDIBLoadStatus gStatus = NDIBLoadStatusMissing;
static const NDIlib_v6 *gApi = NULL;
static const NDIlib_v6 *gTestTable = NULL;
static bool gInitialized = false;
static char gPath[1024] = "";
static char gVersion[160] = "";

// Loads one library file. Never crashes: every failure is a status.
static NDIBLoadStatus loadFile(const char *path, const NDIlib_v6 **apiOut) {
    void *handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (handle == NULL) return NDIBLoadStatusUnreadable;
    // The one documented entry point of an NDI 6 library. An older library lacks it.
    typedef const NDIlib_v6 *(*LoadFunction)(void);
    LoadFunction load = (LoadFunction)dlsym(handle, "NDIlib_v6_load");
    if (load == NULL) { dlclose(handle); return NDIBLoadStatusTooOld; }
    const NDIlib_v6 *api = load();
    if (api == NULL) return NDIBLoadStatusTooOld;       // the library stays loaded: it may have started threads
    if (api->initialize == NULL || api->find_create_v2 == NULL || api->find_destroy == NULL || api->find_wait_for_sources == NULL
        || api->find_get_current_sources == NULL || api->recv_create_v3 == NULL || api->recv_destroy == NULL
        || api->recv_capture_v2 == NULL || api->recv_free_video_v2 == NULL || api->recv_free_audio_v2 == NULL
        || api->recv_free_metadata == NULL || api->recv_get_no_connections == NULL || api->version == NULL
        || api->is_supported_CPU == NULL) {
        return NDIBLoadStatusTooOld;
    }
    if (!api->is_supported_CPU()) return NDIBLoadStatusUnsupportedCPU;
    *apiOut = api;
    return NDIBLoadStatusOK;
}

// Tries the paths in order. A readable NDI 6 library wins at once. Otherwise the most telling failure is reported: a library that loaded but is not
// NDI 6 or not supported, then a file that exists but would not load, and only when no path holds any file, "missing". (A system library that lives
// only in the dyld cache has no file and still loads; that is why dlopen is tried before the file is looked for.)
static NDIBLoadStatus loadFromPaths(const char *const *paths, int count, const NDIlib_v6 **apiOut, const char **pathOut) {
    NDIBLoadStatus best = NDIBLoadStatusMissing;
    for (int i = 0; i < count; i++) {
        if (paths[i] == NULL || paths[i][0] == 0) continue;
        NDIBLoadStatus status = loadFile(paths[i], apiOut);
        if (status == NDIBLoadStatusUnreadable && access(paths[i], F_OK) != 0) continue;      // nothing there at all: next path
        if (status == NDIBLoadStatusOK) { if (pathOut) *pathOut = paths[i]; return status; }
        // A library that loaded but is not usable is more telling than a file that did not load.
        if (best == NDIBLoadStatusMissing || (best == NDIBLoadStatusUnreadable && status != NDIBLoadStatusUnreadable)) best = status;
    }
    return best;
}

static void ensureLoadedLocked(void) {
    if (gLoaded) return;
    gLoaded = true;
    gApi = NULL;
    gPath[0] = 0;
    gVersion[0] = 0;
    if (gTestTable != NULL) {
        gApi = gTestTable;
        gStatus = NDIBLoadStatusOK;
        strlcpy(gPath, "(test table)", sizeof gPath);
        const char *v = gApi->version ? gApi->version() : NULL;
        strlcpy(gVersion, v ? v : "", sizeof gVersion);
        return;
    }
    const char *path = NULL;
    gStatus = loadFromPaths(kSearchPaths, SEARCH_PATH_COUNT, &gApi, &path);
    if (gStatus == NDIBLoadStatusOK) {
        strlcpy(gPath, path ? path : "", sizeof gPath);
        const char *v = gApi->version();
        strlcpy(gVersion, v ? v : "", sizeof gVersion);
    } else {
        gApi = NULL;
    }
}

NDIBLoadStatus NDIBRuntimeStatus(void) {
    pthread_mutex_lock(&gLock);
    ensureLoadedLocked();
    NDIBLoadStatus status = gStatus;
    pthread_mutex_unlock(&gLock);
    return status;
}

const char *NDIBRuntimePath(void) { NDIBRuntimeStatus(); return gPath; }
const char *NDIBRuntimeVersion(void) { NDIBRuntimeStatus(); return gVersion; }
const char *NDIBRedistributableURL(void) { return NDILIB_REDIST_URL; }
const char *NDIBToolsURL(void) { return "https://ndi.video/tools/"; }

NDIBLoadStatus NDIBProbePaths(const char *const *paths, int count) {
    const NDIlib_v6 *api = NULL;
    return loadFromPaths(paths, count, &api, NULL);
}

void NDIBInstallTable(const NDIlib_v6 *table) {
    pthread_mutex_lock(&gLock);
    gTestTable = table;
    gLoaded = false;
    gInitialized = false;
    pthread_mutex_unlock(&gLock);
}

static const NDIlib_v6 *usableApi(void) {
    pthread_mutex_lock(&gLock);
    ensureLoadedLocked();
    const NDIlib_v6 *api = gStatus == NDIBLoadStatusOK ? gApi : NULL;
    pthread_mutex_unlock(&gLock);
    return api;
}

bool NDIBRuntimeInitialize(void) {
    pthread_mutex_lock(&gLock);
    ensureLoadedLocked();
    bool ok = false;
    if (gStatus == NDIBLoadStatusOK && gApi != NULL) {
        if (!gInitialized) gInitialized = gApi->initialize();
        ok = gInitialized;
    }
    pthread_mutex_unlock(&gLock);
    return ok;
}

// MARK: Finder

struct NDIBFinder {
    const NDIlib_v6 *api;
    NDIlib_find_instance_t instance;
    uint32_t count;
    char **names;
    char **urls;
};

NDIBFinder *NDIBFinderCreate(void) {
    const NDIlib_v6 *api = usableApi();
    if (api == NULL || !NDIBRuntimeInitialize()) return NULL;
    NDIlib_find_create_t settings;
    memset(&settings, 0, sizeof settings);
    settings.show_local_sources = true;      // a sender on this Mac must be visible too
    settings.p_groups = NULL;
    settings.p_extra_ips = NULL;
    NDIlib_find_instance_t instance = api->find_create_v2(&settings);
    if (instance == NULL) return NULL;
    NDIBFinder *finder = calloc(1, sizeof *finder);
    if (finder == NULL) { api->find_destroy(instance); return NULL; }
    finder->api = api;
    finder->instance = instance;
    return finder;
}

static void clearFinderList(NDIBFinder *finder) {
    for (uint32_t i = 0; i < finder->count; i++) { free(finder->names[i]); free(finder->urls[i]); }
    free(finder->names);
    free(finder->urls);
    finder->names = NULL;
    finder->urls = NULL;
    finder->count = 0;
}

bool NDIBFinderWait(NDIBFinder *finder, uint32_t timeoutMs) {
    if (finder == NULL) return false;
    return finder->api->find_wait_for_sources(finder->instance, timeoutMs);
}

uint32_t NDIBFinderRefresh(NDIBFinder *finder) {
    if (finder == NULL) return 0;
    clearFinderList(finder);
    uint32_t count = 0;
    const NDIlib_source_t *sources = finder->api->find_get_current_sources(finder->instance, &count);
    if (sources == NULL || count == 0) return 0;
    char **names = calloc(count, sizeof(char *));
    char **urls = calloc(count, sizeof(char *));
    if (names == NULL || urls == NULL) { free(names); free(urls); return 0; }
    uint32_t kept = 0;
    for (uint32_t i = 0; i < count; i++) {
        if (sources[i].p_ndi_name == NULL || sources[i].p_ndi_name[0] == 0) continue;
        names[kept] = strdup(sources[i].p_ndi_name);
        urls[kept] = strdup(sources[i].p_url_address ? sources[i].p_url_address : "");
        if (names[kept] == NULL || urls[kept] == NULL) { free(names[kept]); free(urls[kept]); continue; }
        kept++;
    }
    finder->names = names;
    finder->urls = urls;
    finder->count = kept;
    return kept;
}

const char *NDIBFinderSourceName(const NDIBFinder *finder, uint32_t index) {
    return (finder != NULL && index < finder->count) ? finder->names[index] : NULL;
}

const char *NDIBFinderSourceURL(const NDIBFinder *finder, uint32_t index) {
    return (finder != NULL && index < finder->count) ? finder->urls[index] : NULL;
}

void NDIBFinderDestroy(NDIBFinder *finder) {
    if (finder == NULL) return;
    clearFinderList(finder);
    finder->api->find_destroy(finder->instance);
    free(finder);
}

// MARK: Receiver

struct NDIBReceiver {
    const NDIlib_v6 *api;
    NDIlib_recv_instance_t instance;
    NDIlib_video_frame_v2_t video;
    bool holdsVideo;
};

NDIBReceiver *NDIBReceiverCreate(const char *sourceName) {
    if (sourceName == NULL || sourceName[0] == 0) return NULL;
    const NDIlib_v6 *api = usableApi();
    if (api == NULL || !NDIBRuntimeInitialize()) return NULL;
    NDIlib_recv_create_v3_t settings;
    memset(&settings, 0, sizeof settings);
    settings.source_to_connect_to.p_ndi_name = sourceName;      // by name: the library finds the address itself and keeps looking
    settings.source_to_connect_to.p_url_address = NULL;
    settings.color_format = NDIlib_recv_color_format_BGRX_BGRA;
    settings.bandwidth = NDIlib_recv_bandwidth_highest;
    settings.allow_video_fields = false;                         // whole frames; an interlaced frame is delivered woven, never deinterlaced here
    settings.p_ndi_recv_name = "WorshipFlow";
    NDIlib_recv_instance_t instance = api->recv_create_v3(&settings);
    if (instance == NULL) return NULL;
    NDIBReceiver *receiver = calloc(1, sizeof *receiver);
    if (receiver == NULL) { api->recv_destroy(instance); return NULL; }
    receiver->api = api;
    receiver->instance = instance;
    return receiver;
}

void NDIBReceiverReleaseVideo(NDIBReceiver *receiver) {
    if (receiver == NULL || !receiver->holdsVideo) return;
    receiver->api->recv_free_video_v2(receiver->instance, &receiver->video);
    receiver->holdsVideo = false;
    memset(&receiver->video, 0, sizeof receiver->video);
}

NDIBCaptureResult NDIBReceiverCapture(NDIBReceiver *receiver, uint32_t timeoutMs, NDIBVideoFrame *outVideo) {
    if (receiver == NULL || outVideo == NULL) return NDIBCaptureError;
    NDIBReceiverReleaseVideo(receiver);                        // a frame the caller forgot to give back
    NDIlib_video_frame_v2_t video;
    NDIlib_audio_frame_v2_t audio;
    NDIlib_metadata_frame_t metadata;
    memset(&video, 0, sizeof video);
    memset(&audio, 0, sizeof audio);
    memset(&metadata, 0, sizeof metadata);
    NDIlib_frame_type_e type = receiver->api->recv_capture_v2(receiver->instance, &video, &audio, &metadata, timeoutMs);
    switch (type) {
    case NDIlib_frame_type_none:
        return NDIBCaptureNone;
    case NDIlib_frame_type_video: {
        NDIBPixelKind kind = NDIBPixelKindOther;
        if (video.FourCC == NDIlib_FourCC_video_type_BGRA) kind = NDIBPixelKindBGRA;
        else if (video.FourCC == NDIlib_FourCC_video_type_BGRX) kind = NDIBPixelKindBGRX;
        int stride = video.line_stride_in_bytes == 0 ? video.xres * 4 : video.line_stride_in_bytes;     // 0 means one pixel's size times the width
        bool usable = kind != NDIBPixelKindOther && video.p_data != NULL && video.xres > 0 && video.yres > 0
            && video.xres <= MAX_FRAME_DIMENSION && video.yres <= MAX_FRAME_DIMENSION && stride >= video.xres * 4;
        if (!usable) {
            receiver->api->recv_free_video_v2(receiver->instance, &video);
            return NDIBCaptureError;
        }
        receiver->video = video;
        receiver->holdsVideo = true;
        outVideo->width = video.xres;
        outVideo->height = video.yres;
        outVideo->lineStride = stride;
        outVideo->data = video.p_data;
        outVideo->pixelKind = kind;
        outVideo->frameRateN = video.frame_rate_N;
        outVideo->frameRateD = video.frame_rate_D;
        switch (video.frame_format_type) {
        case NDIlib_frame_format_type_progressive: outVideo->fieldKind = NDIBFieldKindProgressive; break;
        case NDIlib_frame_format_type_interleaved: outVideo->fieldKind = NDIBFieldKindInterleaved; break;
        default: outVideo->fieldKind = NDIBFieldKindField; break;
        }
        outVideo->pictureAspectRatio = video.picture_aspect_ratio;
        return NDIBCaptureVideo;
    }
    case NDIlib_frame_type_audio:
        receiver->api->recv_free_audio_v2(receiver->instance, &audio);          // video only: audio is freed and ignored
        return NDIBCaptureIgnored;
    case NDIlib_frame_type_metadata:
        receiver->api->recv_free_metadata(receiver->instance, &metadata);
        return NDIBCaptureIgnored;
    case NDIlib_frame_type_status_change:
    case NDIlib_frame_type_source_change:
        return NDIBCaptureIgnored;
    default:
        return NDIBCaptureError;
    }
}

int NDIBReceiverConnections(NDIBReceiver *receiver) {
    if (receiver == NULL) return 0;
    return receiver->api->recv_get_no_connections(receiver->instance);
}

void NDIBReceiverDestroy(NDIBReceiver *receiver) {
    if (receiver == NULL) return;
    NDIBReceiverReleaseVideo(receiver);
    receiver->api->recv_destroy(receiver->instance);
    free(receiver);
}
