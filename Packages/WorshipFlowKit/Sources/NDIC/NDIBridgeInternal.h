// MEDIA-004b: what NDIBridge.c and NDIBridgeFakes.c share. Not public: it names NDI SDK types.
#ifndef NDIBridgeInternal_h
#define NDIBridgeInternal_h

#include "Processing.NDI.Lib.h"

/// Makes the bridge use `table` instead of loading the library (tests). NULL goes back to loading. Resets the cached load result. Only safe while no
/// finder or receiver exists.
void NDIBInstallTable(const NDIlib_v6 *table);

#endif
