#import "../Shared/LGPreferenceStorage.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import "../Shared/LGHostRegistry.h"
#import "../Shared/LGLensRectState.h"
#import "LGSymbolResolver.h"
#import "../Shared/LGCoverSheetState.h"
#import "../Shared/LGClockField.h"
#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <time.h>
#include <sys/time.h>
#include <errno.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <sys/sysctl.h>
#include <dirent.h>

#if __has_include(<roothide.h>)
#include <roothide.h>
#else
#ifndef jbroot
#define jbroot(path) (path)
#endif
#endif

// apparently the only path backboardd could write to outside /tmp/ or /var/jb/*
#define LG_LOG_PATH "/var/mobile/Library/Accessibility/lg-backboardd.log"
#define LG_SAFE_MODE_LOG_PATH "/var/mobile/Library/Accessibility/liquidass-safemode.log"
#define LG_SAFE_MODE_STATE_PATH "/var/mobile/Library/Accessibility/liquidass-backboardd-guard.bin"
#define LG_SAFE_MODE_PENDING_PATH "/var/mobile/Library/Accessibility/liquidass-backboardd-alert"
#define LG_GAUSSIAN_IDENTITY_STATE_PATH "/var/mobile/Library/Accessibility/liquidass-gaussian-identity-state.bin"

static CFStringRef const kLGSafeModeNotification =
    CFSTR("dylv.liquidass/BackboarddSafeMode");

static void lgClearAccessibilityFiles(void) {
    const char *directoryPath = "/var/mobile/Library/Accessibility";
    DIR *directory = opendir(directoryPath);
    if (!directory) return;

    struct dirent *entry = NULL;
    while ((entry = readdir(directory))) {
        if (strncmp(entry->d_name, "liquidass", 9) != 0 &&
            strncmp(entry->d_name, "liquidglass", 11) != 0 &&
            strncmp(entry->d_name, "lg-", 3) != 0) continue;
        if (strcmp(entry->d_name, "lg-springboard.log") == 0 ||
            strcmp(entry->d_name, "liquidglass-clock-field.bin") == 0 ||
            strcmp(entry->d_name, "liquidglass-clock-editor-field.bin") == 0 ||
            strcmp(entry->d_name, "liquidglass-clock-poster-fields.bin") == 0 ||
            strcmp(entry->d_name, "liquidass-backboardd-guard.bin") == 0 ||
            strcmp(entry->d_name, "liquidass-backboardd-alert") == 0 ||
            strcmp(entry->d_name, "liquidass-gaussian-identity-state.bin") == 0) continue;
        char path[PATH_MAX] = {};
        snprintf(path, sizeof(path), "%s/%s", directoryPath, entry->d_name);
        unlink(path);
    }
    closedir(directory);
}

typedef struct {
    uint32_t magic;
    uint32_t version;
    int64_t bootTime;
    uint64_t lastStartMilliseconds;
    uint32_t rapidStarts;
    uint32_t disabled;
} LGSafeModeState;

static const uint32_t kLGSafeModeMagic = 0x4c47534d;
static const uint32_t kLGSafeModeVersion = 1;
static const uint64_t kLGSafeModeRapidWindowMilliseconds = 60000;
static const int64_t kLGSafeModeHealthyDelayNanoseconds = 45LL * NSEC_PER_SEC;

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint64_t fingerprint;
    uint32_t mode;
} LGGaussianIdentityState;

static const uint32_t kLGGaussianIdentityMagic = 0x4c474749;
static const uint32_t kLGGaussianIdentityVersion = 1;
static const uint32_t kLGGaussianIdentityProbe = 0;
static const uint32_t kLGGaussianIdentityDisabled = 1;
static const uint32_t kLGGaussianHookProbe = 2;

static uint64_t lgGaussianIdentityFingerprint(void *entry) {
    if (!entry) return 0;
    const uint8_t *bytes = (const uint8_t *)entry;
    uint64_t hash = 1469598103934665603ULL;
    for (size_t i = 0; i < 32; i++) {
        hash ^= bytes[i];
        hash *= 1099511628211ULL;
    }
    return hash;
}

static bool lgReadGaussianIdentityState(LGGaussianIdentityState *state) {
    if (!state) return false;
    int fd = open(LG_GAUSSIAN_IDENTITY_STATE_PATH, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    ssize_t count = read(fd, state, sizeof(*state));
    close(fd);
    return count == (ssize_t)sizeof(*state)
        && state->magic == kLGGaussianIdentityMagic
        && state->version == kLGGaussianIdentityVersion
        && (state->mode == kLGGaussianIdentityProbe
            || state->mode == kLGGaussianIdentityDisabled);
}

static void lgRemoveGaussianIdentityState(void) {
    unlink(LG_GAUSSIAN_IDENTITY_STATE_PATH);
}

static bool lgWriteGaussianIdentityState(uint64_t fingerprint, uint32_t mode) {
    LGGaussianIdentityState state = {
        kLGGaussianIdentityMagic,
        kLGGaussianIdentityVersion,
        fingerprint,
        mode,
    };
    char temporaryPath[PATH_MAX] = {};
    snprintf(temporaryPath, sizeof(temporaryPath), "%s.%d.tmp",
             LG_GAUSSIAN_IDENTITY_STATE_PATH, getpid());
    int fd = open(temporaryPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return false;
    ssize_t count = write(fd, &state, sizeof(state));
    if (count == (ssize_t)sizeof(state)) fsync(fd);
    close(fd);
    if (count != (ssize_t)sizeof(state)
        || rename(temporaryPath, LG_GAUSSIAN_IDENTITY_STATE_PATH) != 0) {
        unlink(temporaryPath);
        return false;
    }
    return true;
}

static int64_t lgBootTimeSeconds(void) {
    struct timeval bootTime = {};
    size_t size = sizeof(bootTime);
    int mib[2] = { CTL_KERN, KERN_BOOTTIME };
    if (sysctl(mib, 2, &bootTime, &size, NULL, 0) != 0) return 0;
    return (int64_t)bootTime.tv_sec;
}

static uint64_t lgMonotonicMilliseconds(void) {
    struct timespec now = {};
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) return 0;
    return (uint64_t)now.tv_sec * 1000ULL + (uint64_t)now.tv_nsec / 1000000ULL;
}

static bool lgReadSafeModeState(LGSafeModeState *state) {
    if (!state) return false;
    int fd = open(LG_SAFE_MODE_STATE_PATH, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    ssize_t count = read(fd, state, sizeof(*state));
    close(fd);
    return count == (ssize_t)sizeof(*state)
        && state->magic == kLGSafeModeMagic
        && state->version == kLGSafeModeVersion;
}

static bool lgWriteSafeModeState(const LGSafeModeState *state) {
    if (!state) return false;
    char temporaryPath[PATH_MAX] = {};
    snprintf(temporaryPath, sizeof(temporaryPath), "%s.%d.tmp",
             LG_SAFE_MODE_STATE_PATH, getpid());
    int fd = open(temporaryPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return false;
    ssize_t count = write(fd, state, sizeof(*state));
    if (count == (ssize_t)sizeof(*state)) fsync(fd);
    close(fd);
    if (count != (ssize_t)sizeof(*state)
        || rename(temporaryPath, LG_SAFE_MODE_STATE_PATH) != 0) {
        unlink(temporaryPath);
        return false;
    }
    return true;
}

static void lgWriteSafeModeNotice(uint32_t starts) {
    int fd = open(LG_SAFE_MODE_LOG_PATH,
                  O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
    if (fd >= 0) {
        char line[192] = {};
        int length = snprintf(line, sizeof(line),
            "liquidass disabled its backboardd hooks after %u rapid starts\n", starts);
        if (length > 0) write(fd, line, (size_t)length);
        close(fd);
    }

    int pending = open(LG_SAFE_MODE_PENDING_PATH,
                       O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (pending >= 0) close(pending);
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        kLGSafeModeNotification, NULL, NULL, true);
}

static bool lgShouldEnterSafeMode(void) {
    int64_t bootTime = lgBootTimeSeconds();
    uint64_t now = lgMonotonicMilliseconds();
    LGSafeModeState state = {};
    bool valid = lgReadSafeModeState(&state);
    if (!valid || !bootTime || state.bootTime != bootTime) {
        state = {};
        state.magic = kLGSafeModeMagic;
        state.version = kLGSafeModeVersion;
        state.bootTime = bootTime;
    }

    if (state.disabled) return true;

    bool rapid = state.lastStartMilliseconds > 0
        && now >= state.lastStartMilliseconds
        && now - state.lastStartMilliseconds <= kLGSafeModeRapidWindowMilliseconds;
    state.rapidStarts = rapid ? state.rapidStarts + 1 : 1;
    state.lastStartMilliseconds = now;
    if (state.rapidStarts >= 3) {
        state.disabled = 1;
        lgWriteSafeModeState(&state);
        lgWriteSafeModeNotice(state.rapidStarts);
        return true;
    }

    lgWriteSafeModeState(&state);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 kLGSafeModeHealthyDelayNanoseconds),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        LGSafeModeState healthy = {};
        if (!lgReadSafeModeState(&healthy)) return;
        if (healthy.bootTime != bootTime || healthy.disabled) return;
        healthy.rapidStarts = 0;
        healthy.lastStartMilliseconds = 0;
        lgWriteSafeModeState(&healthy);
    });
    return false;
}

bool gLGBackboardDebugLogging = false;

static void lglog(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void lglog(const char *fmt, ...) {
    if (!gLGBackboardDebugLogging) return;
    FILE *f = fopen(LG_LOG_PATH, "a");
    if (!f) return;
    struct timeval tv; gettimeofday(&tv, NULL);
    struct tm *t = localtime(&tv.tv_sec);
    char ts[32]; strftime(ts, sizeof(ts), "%H:%M:%S", t);
    fprintf(f, "[LG %s.%03d] ", ts, (int)(tv.tv_usec / 1000));
    va_list ap; va_start(ap, fmt); vfprintf(f, fmt, ap); va_end(ap);
    fputc('\n', f);
    fclose(f);
}
#import <simd/simd.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <os/lock.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unordered_map>
#include <unordered_set>
#include <vector>
#include <algorithm>
#include <cmath>
#include <fcntl.h>

static void *logResolveResult(const char *label, void *resolved) {
    if (resolved)
        lglog("resolve %s: scanner -> %p", label, resolved);
    else
        lglog("resolve %s: FAILED, build not supported by scanner (no fallback)", label);
    return resolved;
}

// must match the springboard filter type
static const char *kCustomFilterTypeName = "dylv.liquidglass.refraction";

// resolved from quartzcore at startup
static ptrdiff_t g_cmdBufOffset = -1;

static ptrdiff_t g_sourceTextureOffset = -1;
static ptrdiff_t g_destinationTextureOffset = -1;
static ptrdiff_t g_contextDestSurfaceOffset = -1;
static ptrdiff_t g_filterAtomOffset = 0x18;

// cloned descriptors need every slot through edge info
static const size_t kVtableSlots = 22;

// match msl natural 8-byte alignment for float2 to prevent struct field layout desync from padding
typedef struct {
    simd_float2 resolution;
    simd_float2 outputResolution;
    simd_float2 screenResolution;
    simd_float2 cardOrigin;
    simd_float2 wallpaperResolution;
    simd_float2 lensOrigin;
    float       radius;
    float       bezelWidth;
    float       glassThickness;
    float       refractionScale;
    float       refractiveIndex;
    simd_float2 wallpaperOrigin;
    simd_float2 samplingTransformX;
    simd_float2 samplingTransformY;
    simd_float2 samplingTransformOffset;
    float       samplingOrientation;
    float       backdropZoom;
    float       shapeScale;
    simd_float2 shapeOrigin;
    simd_float2 shapeSize;
    float       useGlyphMask;
    float       dispersionStrength;
    simd_float4 tintColor;
    simd_float2 validMaxUV; // max sample uv inside the onscreen part of the capture
    float clockOrientation;
} LGUniforms;

typedef void (*Render13Fn)(void*,
                           void*,
                           void*,
                           void*,
                           float,
                           void*,
                           float,
                           bool,
                           void*,
                           void*,
                           float*);
typedef void (*Render14Fn)(void*,
                           void*,
                           void*,
                           void*,
                           float,
                           void*,
                           float,
                           simd_float2,
                           void*,
                           void*,
                           float*);
typedef void     (*StopEncodersFn)(void*);
typedef void (*Render13LegacyFn)(void*, void*, void*, void*, float, void*,
                                 float, float, float, void*, void*, float*);
typedef uint32_t (*InternAtomFn)(const char*);
typedef void     (*AddFilterFn)(uint32_t, void*);
typedef int      (*IdentityFn)(void*, void*);
typedef uint64_t (*EdgeInfoFn)(void*, void*, void*, void*, void*,
                               simd_float2*, bool*);

static StopEncodersFn  g_stopEncoders   = nullptr;
static InternAtomFn    g_internAtom     = nullptr;
static AddFilterFn     g_addFilter      = nullptr;
static Render13Fn      g_origGaussR13   = nullptr; // original render we call after our pass
static Render14Fn      g_origGaussR14   = nullptr;
static Render13LegacyFn g_origGaussR13Legacy = nullptr;
static IdentityFn      g_origGaussIdentity = nullptr;
static EdgeInfoFn      g_origGaussEdgeInfo = nullptr;
static void           *g_gaussCtxValue  = nullptr; // raw gaussian vtable ptr (stripped)
static bool            g_filterRegistered = false;

static void  **g_customVtable = nullptr; // mmapped 22-slot cloned gaussian vtable
static void   *g_customCtx    = nullptr; // mmapped filtersubclass-shaped block

typedef void (*MSHookFunctionFn)(void *, void *, void **);
static MSHookFunctionFn g_hookFunction = nullptr;
static bool             g_useHookPath = false;
static bool             g_gaussianHooksInstalled = false;
static bool             g_legacyRenderABI = false;
static bool             g_floatPairRenderABI = false;
static bool             g_skipGaussianIdentityHook = false;
static bool             g_skipGaussianEdgeHook = false;
static bool             g_skipGaussianRenderHook = false;
static thread_local bool g_inLegacyRender = false;
static thread_local simd_float2 g_legacyRenderOffset = { 0.0f, 0.0f };
static std::unordered_set<uint32_t> g_customAtoms;
static os_unfair_lock g_customAtomsLock = OS_UNFAIR_LOCK_INIT;
static std::unordered_set<uint32_t> g_loggedRenderAtoms;
static os_unfair_lock g_loggedRenderAtomsLock = OS_UNFAIR_LOCK_INIT;

static const bool kIsPACSlice =
#if __has_feature(ptrauth_calls)
    true;
#else
    false;
#endif
static const char *kForceHookPath =
    "/var/mobile/Library/Accessibility/lg_force_hook";

static id<MTLLibrary>              g_shaderLibrary = nil;
static id<MTLBuffer>               g_uniformsBuf  = nil;
static std::unordered_map<NSUInteger, id<MTLRenderPipelineState>> *g_renderPipelines = nullptr;

static os_unfair_lock g_pipelineLock = OS_UNFAIR_LOCK_INIT;
static bool           g_pipelineInit = false;
static NSInteger      g_osMajorVersion = 0;

static os_unfair_lock g_clockFieldLock = OS_UNFAIR_LOCK_INIT;
struct LGClockFieldCache {
    id<MTLTexture> texture;
    uint64_t generation;
    uint64_t producer;
    simd_float2 pointSize;
};
static LGClockFieldCache g_clockFields[2 + LG_CLOCK_POSTER_SLOTS];

static id<MTLTexture> lgClockFieldTexture(id<MTLDevice> device, uint64_t *generation,
                                         uint64_t *producer, simd_float2 *pointSize, uint32_t *orientation, bool editor, int posterSlot) {
    os_unfair_lock_lock(&g_clockFieldLock);
    LGClockFieldCache &cache = g_clockFields[posterSlot >= 0 ? 2 + posterSlot : editor ? 1 : 0];
    LGClockFieldHeader *mapping = posterSlot >= 0 ? LGClockPosterFieldMap(false, posterSlot)
        : editor ? LGClockEditorFieldMap(false) : LGClockFieldMap(false);
    if (mapping) {
        uint64_t before = __atomic_load_n(&mapping->sequence, __ATOMIC_ACQUIRE);
        if (!(before & 1)) {
            LGClockFieldHeader snapshot;
            memcpy(&snapshot, mapping, sizeof(snapshot));
            if (!LGClockFieldValid(&snapshot)) {
                cache.texture = nil;
            } else if (snapshot.generation != cache.generation ||
                       snapshot.producer != cache.producer || cache.texture.device != device) {
                size_t length = (size_t)snapshot.width * snapshot.height * sizeof(float);
                NSMutableData *data = [NSMutableData dataWithLength:length];
                memcpy(data.mutableBytes, mapping + 1, length);
                uint64_t after = __atomic_load_n(&mapping->sequence, __ATOMIC_ACQUIRE);
                if (before == after && !(after & 1)) {
                    NSMutableData *halfData = [NSMutableData dataWithLength:length / 2];
                    const float *values = (const float *)data.bytes;
                    __fp16 *halfValues = (__fp16 *)halfData.mutableBytes;
                    for (size_t index = 0; index < length / sizeof(float); index++)
                        halfValues[index] = values[index];
                    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
                        texture2DDescriptorWithPixelFormat:MTLPixelFormatR16Float
                        width:snapshot.width height:snapshot.height mipmapped:NO];
                    descriptor.usage = MTLTextureUsageShaderRead;
                    descriptor.storageMode = MTLStorageModeShared;
                    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
                    if (texture) {
                        [texture replaceRegion:MTLRegionMake2D(0, 0, snapshot.width, snapshot.height)
                            mipmapLevel:0 withBytes:halfData.bytes bytesPerRow:snapshot.width * sizeof(__fp16)];
                        cache.texture = texture;
                        cache.generation = snapshot.generation;
                        cache.producer = snapshot.producer;
                        cache.pointSize = simd_make_float2(snapshot.pointWidth, snapshot.pointHeight);
                        static unsigned logs;
                        if (logs++ < 3) lglog("clock-field generation=%llu size=%ux%u points=%.1fx%.1f",
                            snapshot.generation, snapshot.width, snapshot.height, snapshot.pointWidth, snapshot.pointHeight);
                    }
                }
            }
        }
        if (__atomic_load_n(&mapping->producer, __ATOMIC_ACQUIRE) != cache.producer)
            cache.texture = nil;
    }
    id<MTLTexture> texture = cache.texture;
    *generation = cache.generation;
    *producer = cache.producer;
    *pointSize = cache.pointSize;
    uint32_t currentOrientation = mapping && cache.texture &&
        __atomic_load_n(&mapping->producer, __ATOMIC_ACQUIRE) == cache.producer
        ? __atomic_load_n(&mapping->orientation, __ATOMIC_ACQUIRE) : 1;
    *orientation = currentOrientation >= 1 && currentOrientation <= 4 ? currentOrientation : 1;
    os_unfair_lock_unlock(&g_clockFieldLock);
    return texture;
}


// clear arc globals before cxa finalization
__attribute__((destructor))
static void liquidGlassShutdown(void) {
    g_shaderLibrary = nil;
    g_uniformsBuf  = nil;
    for (auto &field : g_clockFields) field.texture = nil;
}

static const char *kShaderSrc = R"MSL(
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 resolution;
    float2 outputResolution;
    float2 screenResolution;
    float2 cardOrigin;
    float2 wallpaperResolution;
    float2 lensOrigin;
    float  radius;
    float  bezelWidth;
    float  glassThickness;
    float  refractionScale;
    float  refractiveIndex;
    float2 wallpaperOrigin;
    float2 samplingTransformX;
    float2 samplingTransformY;
    float2 samplingTransformOffset;
    float  samplingOrientation;
    float  backdropZoom;
    float  shapeScale;
    float2 shapeOrigin;
    float2 shapeSize;
    float  useGlyphMask;
    float  dispersionStrength;
    float4 tintColor;
    float2 validMaxUV;
    float clockOrientation;
};

float quartzGlassEdgeProfile(float distanceFromEdge,
                             float refractionHeight) {
    float t = saturate(distanceFromEdge / max(refractionHeight, 0.001));
    return 1.0 - sqrt(t * (2.0 - t));
}

float clockConvexSquircle(float ratio) {
    return pow(1.0 - pow(1.0 - ratio, 4.0), 0.25);
}

float clockRawRefraction(float ratio, float thickness, float bezel, float eta) {
    float position = clamp(ratio, 0.05, 0.95);
    float height = clockConvexSquircle(position);
    float slope = (clockConvexSquircle(position + 0.001) - height) / 0.001;
    float2 normal = float2(-slope, -1.0) / sqrt(slope * slope + 1.0);
    float cosine = -normal.y;
    float discriminant = 1.0 - eta * eta * (1.0 - cosine * cosine);
    if (discriminant < 0.0) return 0.0;
    float projection = eta * cosine + sqrt(discriminant);
    float2 ray = float2(-projection * normal.x, eta - projection * normal.y);
    if (length(ray) < 0.0001 || abs(ray.y) < 0.0001) return 0.0;
    return ray.x * (height * bezel + thickness) / ray.y;
}

float clockSquircleEdgeProfile(float ratio, float thickness, float bezel, float eta) {
    float peak = clockRawRefraction(0.05, thickness, bezel, eta);
    if (abs(peak) < 0.0001) return 0.0;
    return clockRawRefraction(ratio, thickness, bezel, eta) / peak
         * (1.0 - smoothstep(0.0, 1.0, ratio));
}

float bottomRoundedBoxDistance(float2 point, float2 size, float radius) {
    float2 halfSize = size * 0.5;
    float2 centered = point - halfSize;
    float selectedRadius = centered.y > 0.0 ? radius : 0.0;
    float2 q = abs(centered) - halfSize + selectedRadius;
    return min(max(q.x, q.y), 0.0)
         + length(max(q, float2(0.0))) - selectedRadius;
}

float2 backdropSampleUV(float2 capturePx,
                        float2 logicalPx,
                        float2 displacementPx,
                        bool isCoverSheet,
                        constant Uniforms &u,
                        float zoomMix)
{
    float2 sampleUV;
    if (isCoverSheet) {
        sampleUV = (capturePx + displacementPx) / u.resolution;
    } else {
        float2 screenPx = u.cardOrigin + logicalPx + displacementPx;
        float2 mapped   = u.samplingTransformOffset
                        + screenPx.x * u.samplingTransformX
                        + screenPx.y * u.samplingTransformY;
        float2 imgPx    = mapped - u.wallpaperOrigin;
        sampleUV = imgPx / u.wallpaperResolution;

        int ori = int(round(u.samplingOrientation));
        if      (ori == 2) sampleUV = float2(1.0 - sampleUV.x, 1.0 - sampleUV.y);
        else if (ori == 3) sampleUV = float2(1.0 - sampleUV.y,       sampleUV.x);
        else if (ori == 4) sampleUV = float2(      sampleUV.y,  1.0 - sampleUV.x);
    }

    float zoom = max(u.backdropZoom, 0.01);
    if (u.shapeSize.x > 0.5 && u.shapeSize.y > 0.5) {
        float eased = mix(1.0, zoom, clamp(zoomMix, 0.0, 1.0));
        float2 centre = (u.shapeOrigin + u.shapeSize * 0.5) / u.resolution;
        sampleUV.y = centre.y + (sampleUV.y - centre.y) / eased;
    } else if (clamp(u.shapeScale, 0.05, 1.0) < 0.999) {
        sampleUV.y = 0.5 + (sampleUV.y - 0.5) / zoom;
    } else {
        sampleUV = float2(0.5) + (sampleUV - float2(0.5)) / zoom;
    }
    // never sample beyond the part of the capture that actually exists on screen
    return clamp(sampleUV, float2(0.0), u.validMaxUV);
}

float4 lgRescueSample(texture2d<float, access::sample> src, sampler s,
                      constant Uniforms &u, float2 uv)
{
    float4 c = src.sample(s, uv);
    if (c.a >= 0.01) return c;
    float2 centre = (u.shapeSize.x > 0.5 && u.shapeSize.y > 0.5)
        ? (u.shapeOrigin + u.shapeSize * 0.5) / u.resolution : float2(0.5);
    for (int i = 1; i <= 8; i++) {
        float2 uv2 = clamp(mix(uv, centre, float(i) * 0.05), float2(0.0), u.validMaxUV);
        c = src.sample(s, uv2);
        if (c.a >= 0.01) return c;
    }
    return c;
}

float4 liquidGlassPixel(texture2d<float, access::sample> src,
                        texture2d<float, access::sample> glyphField,
                        constant Uniforms &u, float2 localUV)
{
    constexpr sampler s(filter::linear, address::clamp_to_edge);

    bool isCoverSheet = u.useGlyphMask < -0.5;
    bool isKeyboard = u.useGlyphMask > 0.0 && u.useGlyphMask < 0.5;
    bool isClock = u.useGlyphMask > 1.5;
    float2 captureUV = localUV;
    float2 capturePx = localUV * u.resolution;
    float2 px = capturePx;
    float fw = u.resolution.x, fh = u.resolution.y;
    float coverOrientation = isCoverSheet ? -u.useGlyphMask : 0.0;
    if (isCoverSheet && coverOrientation == 2.0) {

        px = float2(u.resolution.x - capturePx.x,
                    u.resolution.y - capturePx.y);
    } else if (isCoverSheet && coverOrientation == 3.0) {

        px = float2(capturePx.y, u.resolution.x - capturePx.x);
        fw = u.resolution.y;
        fh = u.resolution.x;
    } else if (isCoverSheet && coverOrientation == 4.0) {

        px = float2(u.resolution.y - capturePx.y, capturePx.x);
        fw = u.resolution.y;
        fh = u.resolution.x;
    }
    // cock interiors and displaced edges must share the same src mapping when core anim capture/output extents differ
    if (isClock)
        captureUV = backdropSampleUV(capturePx, px, float2(0.0), false, u, 0.0);
    float  R        = u.radius, bezel = u.bezelWidth;
    float  eta      = 1.0 / u.refractiveIndex;
    float  shortest = min(fw, fh);

    float signedDistance;
    float distFromSide;
    float2 dir;
    float edgeOpacity;
    bool subShape = false;
    float cornerBlend = 0.0;
    if (isClock) {
        float2 fieldSize = all(u.shapeSize > float2(0.5)) ? u.shapeSize : u.resolution;
        float2 fieldUV = (capturePx - u.shapeOrigin) / fieldSize;
        if (u.clockOrientation == 2.0) fieldUV = 1.0 - fieldUV;
        else if (u.clockOrientation == 3.0) fieldUV = float2(fieldUV.y, 1.0 - fieldUV.x);
        else if (u.clockOrientation == 4.0) fieldUV = float2(1.0 - fieldUV.y, fieldUV.x);
        if (u.clockOrientation >= 3.0) fieldSize = fieldSize.yx;
        if (any(fieldUV < float2(0.0)) || any(fieldUV >= float2(1.0)))
            return float4(src.sample(s, captureUV).rgb, 1.0);
        float distance = glyphField.sample(s, fieldUV).r;
        if (!isfinite(distance)) return float4(0.0);
        float pixelsPerPoint = min(fieldSize.x / u.lensOrigin.x, fieldSize.y / u.lensOrigin.y);
        signedDistance = distance * pixelsPerPoint;
        edgeOpacity = 1.0;
        float2 texel = 1.0 / float2(glyphField.get_width(), glyphField.get_height());
        float2 gradient = float2(
            glyphField.sample(s, fieldUV + float2(texel.x, 0)).r - glyphField.sample(s, fieldUV - float2(texel.x, 0)).r,
            glyphField.sample(s, fieldUV + float2(0, texel.y)).r - glyphField.sample(s, fieldUV - float2(0, texel.y)).r);
        gradient /= max(texel * u.lensOrigin, float2(0.001));
        float magnitude = length(gradient);
        dir = magnitude > 0.001 ? gradient / magnitude : float2(0);
        if (bezel > 0.001 && abs(signedDistance) < bezel && magnitude > 0.001) {
            float2 inwardUV = fieldUV - dir * (signedDistance + bezel) / fieldSize;
            float opposingDistance = glyphField.sample(s, inwardUV).r * pixelsPerPoint;
            bezel = clamp(0.5 * (bezel - opposingDistance), 0.0, bezel);
        }
        distFromSide = abs(signedDistance);
        R = 0.0;
    } else {
        R = clamp(R, 0.0, shortest * 0.5);

        float shapeScale = clamp(u.shapeScale, 0.05, 1.0);
        float2 shapeInset = float2(0.0);
        if (u.shapeSize.x > 0.5 && u.shapeSize.y > 0.5) {
            subShape = true;
            shapeInset = u.shapeOrigin;
            fw = u.shapeSize.x;
            fh = u.shapeSize.y;
            shortest = min(fw, fh);
            R = clamp(R, 0.0, shortest * 0.5);
        } else if (shapeScale < 0.999) {
            subShape = true;
            shapeInset = float2(fw, fh) * (1.0 - shapeScale) * 0.5;
            fw *= shapeScale;
            fh *= shapeScale;
            shortest = min(fw, fh);
            R = clamp(R, 0.0, shortest * 0.5);
        }

        float2 lensPx = px - (isCoverSheet ? u.lensOrigin : shapeInset);
        if (isKeyboard) {
            fh += max(R, bezel);
            shortest = min(fw, fh);
        }
        float2 halfSize = float2(fw, fh) * 0.5;
        float2 p = lensPx - halfSize;
        float2 core;
        cornerBlend = 0.0;
        if (isCoverSheet) {

            R = min(R, shortest * 0.5);
            core = halfSize;
            signedDistance = bottomRoundedBoxDistance(
                lensPx, float2(fw, fh), R);
        } else if (R >= shortest * 0.49 || R < 0.5) {
            core = max(halfSize - float2(R), float2(0.0));
            float2 q = abs(p) - core;
            signedDistance = length(max(q, float2(0.0)))
                           + min(max(q.x, q.y), 0.0) - R;
            cornerBlend = saturate(min(q.x, q.y) / max(R, 0.001));
        } else {
            constexpr float continuousCornerExtent = 1.528;
            float2 extent = min(float2(R * continuousCornerExtent), halfSize);
            core = max(halfSize - extent, float2(0.0));
            float2 q = abs(p) - core;
            float2 corner = max(q, float2(0.0));
            float2 normalized = corner / max(extent, float2(0.001));
            float superLength = pow(pow(normalized.x, 4.0) +
                                    pow(normalized.y, 4.0), 0.25);
            if (q.x <= 0.0 && q.y <= 0.0) {

                signedDistance = -min(halfSize.x - abs(p.x),
                                      halfSize.y - abs(p.y));
            } else {
                signedDistance = (superLength - 1.0) * min(extent.x, extent.y);
            }
            cornerBlend = saturate(min(q.x, q.y) /
                                   max(min(extent.x, extent.y), 0.001));
        }
        if (signedDistance > (subShape ? 0.0 : 1.0)) {
            return subShape ? float4(0.0) : src.sample(s, captureUV);
        }

        distFromSide = max(0.0, -signedDistance);
        float2 cornerDelta = max(abs(p) - core, float2(0.0));
        float2 normalDelta;
        if (isCoverSheet) {
            float2 size = float2(fw, fh);
            float dx = bottomRoundedBoxDistance(
                           lensPx + float2(1.0, 0.0), size, R)
                     - bottomRoundedBoxDistance(
                           lensPx - float2(1.0, 0.0), size, R);
            float dy = bottomRoundedBoxDistance(
                           lensPx + float2(0.0, 1.0), size, R)
                     - bottomRoundedBoxDistance(
                           lensPx - float2(0.0, 1.0), size, R);
            normalDelta = float2(dx, dy);
        } else if (R < shortest * 0.49 && R >= 0.5 &&
            cornerDelta.x > 0.0 && cornerDelta.y > 0.0) {
            float2 t = cornerDelta / max(cornerDelta.x + cornerDelta.y, 0.0001);
            normalDelta = sign(p) * t;
        } else {
            float2 nearestCore = clamp(p, -core, core);
            normalDelta = p - nearestCore;
        }
        float normalLength = length(normalDelta);
        if (normalLength > 0.001) {
            dir = normalDelta / normalLength;
        } else {
            float dL = lensPx.x, dR = fw - lensPx.x;
            float dT = lensPx.y, dB = fh - lensPx.y;
            float dm = min(min(dL, dR), min(dT, dB));
            dir = float2((dL < dR && dL == dm) ? -1.0 : (dR <= dL && dR == dm) ?  1.0 : 0.0,
                         (dT < dB && dT == dm) ? -1.0 : (dB <= dT && dB == dm) ?  1.0 : 0.0);
        }
        edgeOpacity = subShape ? 1.0
                               : clamp(1.0 - max(0.0, signedDistance), 0.0, 1.0);
    }

    if (u.useGlyphMask < 0.5 && !isCoverSheet && !isKeyboard &&
        R >= 0.5 && bezel > R) {
        float cornerScale = R >= shortest * 0.49 ? R
                                                 : min(R * 1.528, shortest * 0.5);
        float taper = cornerBlend * cornerBlend * (3.0 - 2.0 * cornerBlend);
        bezel = mix(bezel, min(bezel, cornerScale), taper);
    }

    if (u.refractionScale < 0.0) {
        float top = subShape ? u.shapeOrigin.y : 0.0;
        float height = subShape ? u.shapeSize.y : u.resolution.y;
        float verticalDistance = min(px.y - top, top + height - px.y);
        float zoomSpan = height * 0.3;
        if (zoomSpan <= 0.001 || verticalDistance >= zoomSpan)
            return src.sample(s, captureUV);
        float zoomMix = clamp(1.0 - verticalDistance / zoomSpan, 0.0, 1.0);
        zoomMix = zoomMix * zoomMix * (3.0 - 2.0 * zoomMix);
        float2 zoomUV = backdropSampleUV(capturePx, px, float2(0.0), false, u, zoomMix);
        return src.sample(s, zoomUV);
    }

    if ((R < shortest * 0.45 || subShape) && distFromSide >= bezel) {
        float4 flat = src.sample(s, captureUV);
        flat.rgb = mix(flat.rgb, u.tintColor.rgb, u.tintColor.a);
        return flat;
    }

    float normDisp = (distFromSide < bezel) ?
        (isClock ? clockSquircleEdgeProfile(clamp(distFromSide / max(bezel, 0.001), 0.0, 1.0),
                                            u.glassThickness, bezel, eta)
                 : quartzGlassEdgeProfile(distFromSide,
                                           min(max(u.glassThickness, 1.0), bezel))) : 0.0;
    if ((isCoverSheet && dir.y <= -abs(dir.x)) ||
        (isKeyboard && dir.y >= abs(dir.x))) normDisp = 0.0;

    float2 textureDir = dir;
    if ((isCoverSheet && coverOrientation == 2.0) || (isClock && u.clockOrientation == 2.0)) {

        textureDir = -dir;
    } else if ((isCoverSheet && coverOrientation == 3.0) || (isClock && u.clockOrientation == 3.0)) {

        textureDir = float2(-dir.y, dir.x);
    } else if ((isCoverSheet && coverOrientation == 4.0) || (isClock && u.clockOrientation == 4.0)) {

        textureDir = float2(dir.y, -dir.x);
    }
    float2 dispPx = -textureDir * normDisp * bezel
                  * u.refractionScale * edgeOpacity;
    if (isClock) dispPx *= 1.4;

    float dispersion = clamp(u.dispersionStrength, 0.0, 20.0);
    constexpr float zoomRampSpan = 0.3;
    float zoomMix = bezel > 0.001
        ? clamp((1.0 - distFromSide / bezel) / zoomRampSpan, 0.0, 1.0) : 0.0;
    zoomMix = zoomMix * zoomMix * (3.0 - 2.0 * zoomMix);
    float2 greenUV = backdropSampleUV(capturePx, px, dispPx,
                                      isCoverSheet, u, zoomMix);
    float4 greenSample = src.sample(s, greenUV);

    float4 fallback = float4(0.0);
    bool loadedFallback = false;
    if (greenSample.a < 0.01) {
        fallback = lgRescueSample(src, s, u, captureUV);
        loadedFallback = true;
        greenSample = fallback;
    }
    if (greenSample.a < 0.01) return float4(0.0);

    float4 bg = greenSample;
    if (dispersion > 0.001 && dot(dispPx, dispPx) > 0.0001) {
        float2 aberrationPx = -textureDir * normDisp * dispersion * 8.0 * edgeOpacity;
        float3 accumulated = float3(0.0);
        float accumulatedAlpha = 0.0;

        for (int i = 0; i < 3; i++) {
            float weight = 1.0 - float(i) / 3.0;
            float2 uv = backdropSampleUV(capturePx, px,
                                          dispPx + aberrationPx * weight,
                                          isCoverSheet, u, zoomMix);
            float4 sample = src.sample(s, uv);
            if (sample.a < 0.01) {
                if (!loadedFallback) {
                    fallback = lgRescueSample(src, s, u, captureUV);
                    loadedFallback = true;
                }
                sample = fallback;
            }
            accumulated.r += sample.r * weight;
            accumulated.g += sample.g * (1.0 - weight);
            accumulatedAlpha += sample.a;
        }

        for (int i = 0; i < 4; i++) {
            float weight = float(i) / 3.0;
            float2 uv = backdropSampleUV(capturePx, px,
                                          dispPx - aberrationPx * weight,
                                          isCoverSheet, u, zoomMix);
            float4 sample = src.sample(s, uv);
            if (sample.a < 0.01) {
                if (!loadedFallback) {
                    fallback = lgRescueSample(src, s, u, captureUV);
                    loadedFallback = true;
                }
                sample = fallback;
            }
            accumulated.g += sample.g * (1.0 - weight);
            accumulated.b += sample.b * weight;
            accumulatedAlpha += sample.a;
        }

        bg.rgb = accumulated * float3(0.5, 1.0 / 3.0, 0.5);
        bg.a = accumulatedAlpha / 7.0;
    }

    float3 outRGB = mix(bg.rgb, u.tintColor.rgb, u.tintColor.a);
    if (isClock) {
        return float4(outRGB, 1.0);
    }
    return float4(outRGB, edgeOpacity);
}

struct LGVertexOut {
    float4 position [[position]];
};

vertex LGVertexOut liquidGlassVertex(uint vertexID [[vertex_id]])
{
    constexpr float2 positions[] = {
        float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0)
    };
    LGVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    return out;
}


fragment float4 liquidGlassFragment(
    LGVertexOut in [[stage_in]],
    texture2d<float, access::sample> src [[texture(0)]],
    texture2d<float, access::sample> glyphField [[texture(1)]],
    constant Uniforms &u [[buffer(0)]])
{
    float2 localUV = in.position.xy / max(u.outputResolution, float2(1.0));
    if (any(localUV < float2(0.0)) || any(localUV >= float2(1.0))) return float4(0.0);
    if (u.useGlyphMask > 2.5) return float4(0.0);
    return liquidGlassPixel(src, glyphField, u, localUV);
}

)MSL";

static void ensurePipeline(__unsafe_unretained id<MTLDevice> device) {
    os_unfair_lock_lock(&g_pipelineLock);
    if (!g_pipelineInit) {
        g_pipelineInit = true; // set first so a compile failure doesnt spin

        NSError *err = nil;
        NSString *src = [NSString stringWithUTF8String:kShaderSrc];
        id<MTLLibrary> lib = [device newLibraryWithSource:src options:nil error:&err];
        if (!lib) {
            lglog("Metal compile failed: %s", err.localizedDescription.UTF8String);
            os_unfair_lock_unlock(&g_pipelineLock);
            return;
        }
        g_shaderLibrary = lib;
        lglog("shader library ready");
    }
    os_unfair_lock_unlock(&g_pipelineLock);
}

static id<MTLRenderPipelineState>
renderPipelineForFormat(__unsafe_unretained id<MTLDevice> device, MTLPixelFormat format) {
    ensurePipeline(device);
    if (!g_shaderLibrary || !g_renderPipelines) return nil;

    os_unfair_lock_lock(&g_pipelineLock);
    auto found = g_renderPipelines->find((NSUInteger)format);
    if (found != g_renderPipelines->end()) {
        id<MTLRenderPipelineState> pipeline = found->second;
        os_unfair_lock_unlock(&g_pipelineLock);
        return pipeline;
    }

    id<MTLFunction> vertex = [g_shaderLibrary newFunctionWithName:@"liquidGlassVertex"];
    id<MTLFunction> fragment = [g_shaderLibrary newFunctionWithName:@"liquidGlassFragment"];
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = vertex;
    descriptor.fragmentFunction = fragment;
    descriptor.colorAttachments[0].pixelFormat = format;

    NSError *error = nil;
    id<MTLRenderPipelineState> pipeline =
        [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if (pipeline) {
        (*g_renderPipelines)[(NSUInteger)format] = pipeline;
        lglog("render pipeline ready fmt=%lu", (unsigned long)format);
    } else {
        lglog("Render pipeline state failed fmt=%lu: %s",
              (unsigned long)format, error.localizedDescription.UTF8String);
    }
    os_unfair_lock_unlock(&g_pipelineLock);
    return pipeline;
}

// radius and bezel scale from the shortest surface side


static const float kCornerRadiusRatio = 28.0f / 220.0f;
static const float kMaxBezelPx        = 34.0f;

static void ensureUniforms(__unsafe_unretained id<MTLDevice> device, uint64_t w, uint64_t h) {
    if (g_uniformsBuf) return; // buffer itself only needs allocating once

    g_uniformsBuf = [device newBufferWithLength:sizeof(LGUniforms)
                                        options:MTLResourceStorageModeShared];
    if (!g_uniformsBuf) return;

    LGUniforms *u = (LGUniforms *)g_uniformsBuf.contents;

    // unused placeholder kept for uniform layout
    u->screenResolution = simd_make_float2(750.f, 1334.f);
    u->cardOrigin               = simd_make_float2(0.f, 0.f);
    u->glassThickness          = 18.f;
    u->refractionScale         = 2.6f;
    u->refractiveIndex         = 1.85f;
    u->wallpaperOrigin         = simd_make_float2(0.f, 0.f);
    u->samplingTransformX      = simd_make_float2(1.f, 0.f);
    u->samplingTransformY      = simd_make_float2(0.f, 1.f);
    u->samplingTransformOffset = simd_make_float2(0.f, 0.f);
    u->samplingOrientation     = 1.f;
    u->backdropZoom            = 1.f;
    u->shapeScale              = 1.f;
    u->shapeOrigin             = simd_make_float2(0.f, 0.f);
    u->shapeSize               = simd_make_float2(0.f, 0.f);
    u->useGlyphMask            = 0.f;
    u->dispersionStrength      = 5.0f;
    lglog("uniforms buffer allocated (geometry refreshed per-frame)");
}

static void updateUniformsForFrame(uint64_t w, uint64_t h) {
    if (!g_uniformsBuf) return;
    LGUniforms *u = (LGUniforms *)g_uniformsBuf.contents;

    float fw = (float)w, fh = (float)h;
    float shortest = fminf(fw, fh);

    u->resolution          = simd_make_float2(fw, fh);
    u->outputResolution    = simd_make_float2(fw, fh);
    u->wallpaperResolution = simd_make_float2(fw, fh);
    u->clockOrientation = 1.0f;
    u->lensOrigin          = simd_make_float2(0.f, 0.f);
    u->radius              = kCornerRadiusRatio * shortest;
    u->bezelWidth           = kMaxBezelPx;
}

typedef struct {
    const char *typeName;
    const char *prefPrefix;
    uint32_t    atom;
    float       radiusRatio;
    float       bezelWidthPoints;
    float       glassThickness;
    float       refractionScale;
    float       refractiveIndex;
    float       dispersionStrength;
    float       tintR, tintG, tintB, tintStrength;
    float       darkTintR, darkTintG, darkTintB, darkTintStrength;
} LGHostParams;

static const LGHostParams kHostDefaults[] = {
#define LG_BACKBOARDD_HOST(identifier, type, prefix, radius, bezel, thickness, refraction, index, blurValue, specular, dispersion, lightTint, darkTint) \
    { type, prefix, 0, radius, bezel, thickness, refraction, index, dispersion },
    LG_HOST_REGISTRY(LG_BACKBOARDD_HOST)
#undef LG_BACKBOARDD_HOST
};
static const int kHostCount = (int)(sizeof(kHostDefaults) / sizeof(kHostDefaults[0]));
static_assert(kHostCount == LGHostIdentifierCount, "registry and renderer host order diverged");
static LGHostParams g_hostParams[kHostCount];
static uint32_t g_darkAtoms[kHostCount];
static bool         g_hostParamsInit = false;
static float        g_coverSheetCornerRadiusPoints = 64.0f;

struct LGRadiusRoute { int host; float radiusRatio; bool dark; };
static std::unordered_map<uint32_t, LGRadiusRoute> g_radiusRoutes;
static std::unordered_map<uint32_t, int> g_clockPosterRoutes;
struct LGHostRoute { int host; bool dark; };
static std::unordered_map<uint32_t, LGHostRoute> g_refreshRoutes;
struct LGDynamicRoute { LGHostParams params; float radiusRatio; bool dark; };
static std::unordered_map<uint32_t, LGDynamicRoute> g_dynamicRoutes;
static os_unfair_lock g_dynamicRoutesLock = OS_UNFAIR_LOCK_INIT;
static void *g_registrationDescriptor;
static const int kDynamicRadiusSteps = 32;

static bool lgUsesDynamicRadiusRoute(int host) {

    (void)host; return true;
}

static const LGHostParams *lgHostParamsForAtom(uint32_t atom, bool *dark) {
    if (dark) *dark = false;
    os_unfair_lock_lock(&g_dynamicRoutesLock);
    auto dynamicRoute = g_dynamicRoutes.find(atom);
    if (dynamicRoute != g_dynamicRoutes.end()) {
        static thread_local LGHostParams routed;
        routed = dynamicRoute->second.params;
        routed.radiusRatio = dynamicRoute->second.radiusRatio;
        if (dark) *dark = dynamicRoute->second.dark;
        os_unfair_lock_unlock(&g_dynamicRoutesLock);
        return &routed;
    }
    os_unfair_lock_unlock(&g_dynamicRoutesLock);
    auto route = g_radiusRoutes.find(atom);
    if (route != g_radiusRoutes.end()) {
        static thread_local LGHostParams routed;
        routed = g_hostParams[route->second.host];
        routed.radiusRatio = route->second.radiusRatio;
        if (dark) *dark = route->second.dark;
        return &routed;
    }
    auto refreshRoute = g_refreshRoutes.find(atom);
    if (refreshRoute != g_refreshRoutes.end()) {
        if (dark) *dark = refreshRoute->second.dark;
        return &g_hostParams[refreshRoute->second.host];
    }
    if (atom) for (int i = 1; i < kHostCount; i++)
        if (g_hostParams[i].atom == atom || g_darkAtoms[i] == atom) {
            if (dark) *dark = g_darkAtoms[i] == atom;
            return &g_hostParams[i];
        }
    return &g_hostParams[0];
}

static NSString *lgPrefsPath(void) {
    static NSString *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cached = LGPreferencesPath();
    });
    return cached;
}
static NSString * const kLGPrefsReloadNote = @"dylv.liquidassprefs/Reload";
static CFStringRef const kLGParametersReloadedNote =
    CFSTR("dylv.liquidglass/ParametersReloaded");

static bool lgDecodeTintColor(NSString *hex, simd_float4 *out);

static void lgApplyHistoricalTintDefault(int host, LGHostParams *p, bool dark) {
    if (host < 0 || host >= LGHostIdentifierCount || !p) return;
    const LGHostDefinition *definition = &kLGHostRegistry[host];
    NSString *hex = [NSString stringWithUTF8String:dark
        ? definition->darkTintHex : definition->lightTintHex];
    simd_float4 tint;
    if (!lgDecodeTintColor(hex, &tint)) return;
    float *c = dark ? &p->darkTintR : &p->tintR;
    c[0] = tint.x; c[1] = tint.y; c[2] = tint.z; c[3] = tint.w;
}

static bool lgDecodeTintColor(NSString *hex, simd_float4 *out) {
    float components[4];
    if (![hex isKindOfClass:NSString.class] || !out || !LGDecodeRGBAHex(hex.UTF8String, components)) return false;
    *out = simd_make_float4(components[0], components[1], components[2], components[3]);
    return true;
}

static void lgReloadHostPrefs(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:lgPrefsPath()];
    NSNumber *debugLogging = prefs[@"Debug.Logging.Enabled"];
    gLGBackboardDebugLogging = [debugLogging isKindOfClass:NSNumber.class]
        ? debugLogging.boolValue : false;
    g_coverSheetCornerRadiusPoints = 64.0f;
    NSNumber *coverSheetCornerRadius = prefs[@"CoverSheet.CornerRadius"];
    if ([coverSheetCornerRadius isKindOfClass:[NSNumber class]]) {
        g_coverSheetCornerRadiusPoints = fmaxf(0.0f, coverSheetCornerRadius.floatValue);
    }
    int overrides = 0;
    for (int i = 0; i < kHostCount; i++) {
        uint32_t keepAtom = g_hostParamsInit ? g_hostParams[i].atom : 0;
        uint32_t keepDarkAtom = g_hostParamsInit ? g_darkAtoms[i] : 0;
        g_hostParams[i] = kHostDefaults[i];
        g_hostParams[i].atom = keepAtom;
        g_darkAtoms[i] = keepDarkAtom;
        if (i > 0) { lgApplyHistoricalTintDefault(i, &g_hostParams[i], false); lgApplyHistoricalTintDefault(i, &g_hostParams[i], true); }
        if (!prefs) continue;
        NSString *p = [NSString stringWithUTF8String:kHostDefaults[i].prefPrefix];
        NSNumber *v;
        #define LG_OVR(field, key) \
            if ((v = prefs[[p stringByAppendingString:@"." key]]) && \
                [v isKindOfClass:[NSNumber class]]) { g_hostParams[i].field = v.floatValue; overrides++; }

        LG_OVR(bezelWidthPoints,  @"BezelWidth");
        LG_OVR(glassThickness,     @"GlassThickness");
        LG_OVR(refractionScale,    @"RefractionScale");
        LG_OVR(refractiveIndex,    @"RefractiveIndex");
        LG_OVR(dispersionStrength, @"DispersionStrength");
        LG_OVR(tintR,           @"TintR");
        LG_OVR(tintG,           @"TintG");
        LG_OVR(tintB,           @"TintB");
        LG_OVR(tintStrength,    @"TintStrength");
        #undef LG_OVR
        NSNumber *dispersionEnabled = prefs[[p stringByAppendingString:@".DispersionEnabled"]];
        if ([dispersionEnabled isKindOfClass:[NSNumber class]]) {
            if (!dispersionEnabled.boolValue) g_hostParams[i].dispersionStrength = 0.0f;
            overrides++;
        }
        NSString *tintHex = prefs[[p stringByAppendingString:@".LightTintColor"]];
        simd_float4 tint;
        if (lgDecodeTintColor(tintHex, &tint)) {
            g_hostParams[i].tintR = tint.x; g_hostParams[i].tintG = tint.y;
            g_hostParams[i].tintB = tint.z; g_hostParams[i].tintStrength = tint.w;
            overrides++;
        }
        if (lgDecodeTintColor(prefs[[p stringByAppendingString:@".DarkTintColor"]], &tint)) {
            g_hostParams[i].darkTintR = tint.x; g_hostParams[i].darkTintG = tint.y;
            g_hostParams[i].darkTintB = tint.z; g_hostParams[i].darkTintStrength = tint.w;
            overrides++;
        }
    }
    g_hostParamsInit = true;
    lglog("lgReloadHostPrefs: %s (%d hosts, %d overrides) banner.bezel=%.3f refr=%.2f",
          prefs ? "loaded prefs" : "defaults", kHostCount, overrides,
          g_hostParams[4].bezelWidthPoints, g_hostParams[4].refractionScale);
}

static void lgRegisterCustomRuleAtomsFromPrefs(void *descriptor);

static void lgPrefsReloadCallback(CFNotificationCenterRef c, void *o, CFStringRef n,
                                   const void *obj, CFDictionaryRef info) {
    lglog("prefs Reload received; re-reading %s", lgPrefsPath().UTF8String);
    lgReloadHostPrefs();
    if (g_registrationDescriptor)
        lgRegisterCustomRuleAtomsFromPrefs(g_registrationDescriptor);

    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        kLGParametersReloadedNote, NULL, NULL, true);
    lglog("prefs parameters ready notification posted");
}

static void lgStartPrefsObserver(void) {
    lgReloadHostPrefs();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
        NULL, lgPrefsReloadCallback, (__bridge CFStringRef)kLGPrefsReloadNote,
        NULL, CFNotificationSuspensionBehaviorCoalesce);
}

static bool lgSafeRead(const void *addr, void *out, size_t len) {
    if ((uintptr_t)addr < 0x10000) return false;
    vm_size_t got = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)addr,
                                         (vm_size_t)len, (vm_address_t)out, &got);
    return kr == KERN_SUCCESS && got == len;
}

static void lgLogEdgeGeometry(const char *prefix, uint32_t atom, void *layer,
                              uint8_t *surf, uint64_t srcW, uint64_t srcH,
                              uint64_t dstW, uint64_t dstH, float scale) {
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static unsigned lines = 0;
    static struct { void *layer; int32_t rect[4]; double b[4]; uint64_t w, h; } last[32];
    static int lastCount = 0;
    if (!gLGBackboardDebugLogging) return;

    int32_t rect[4] = {0, 0, 0, 0};
    bool haveRect = lgSafeRead(surf + 0x20, rect, sizeof(rect));
    double b[4] = {0, 0, 0, 0};
    bool haveB = false;
    void *renderLayer = nullptr;
    if (layer && lgSafeRead((uint8_t *)layer + 0x18, &renderLayer, sizeof(renderLayer)))
        haveB = lgSafeRead((uint8_t *)renderLayer + 0x40, b, sizeof(b));

    os_unfair_lock_lock(&lock);
    int slot = -1;
    for (int i = 0; i < lastCount; i++) if (last[i].layer == layer) { slot = i; break; }
    if (slot < 0 && lastCount < 32) { slot = lastCount++; last[slot].layer = layer; last[slot].w = 0; }
    bool changed = slot < 0 || memcmp(last[slot].rect, rect, sizeof(rect)) ||
                   memcmp(last[slot].b, b, sizeof(b)) ||
                   last[slot].w != srcW || last[slot].h != srcH;
    if (slot >= 0) {
        memcpy(last[slot].rect, rect, sizeof(rect));
        memcpy(last[slot].b, b, sizeof(b));
        last[slot].w = srcW; last[slot].h = srcH;
    }
    bool emit = changed && lines < 1500;
    if (emit) lines++;
    os_unfair_lock_unlock(&lock);
    if (!emit) return;

    lglog("EDGE host=%s atom=0x%x layer=%p src=%llux%llu dst=%llux%llu scale=%.3f "
          "surfRect=%s[%d,%d %dx%d] layerBounds=%s[%.1f,%.1f %.1fx%.1f] "
          "capOriginX=%d capOriginY=%d capEndX=%d capEndY=%d",
          prefix, atom, layer, srcW, srcH, dstW, dstH, scale,
          haveRect ? "" : "UNREADABLE", rect[0], rect[1], rect[2], rect[3],
          haveB ? "" : "UNREADABLE", b[0], b[1], b[2], b[3],
          rect[0], rect[1], rect[0] + rect[2], rect[1] + rect[3]);
}

static void CR13(void *self, void *filter, void *layer, void *ctx,
                               float opacity, void *surface, float scale,
                               bool flag, void *cm, void *shape, float *out)
{
    static uint64_t tsum_stop = 0, tsum_ours = 0, tsum_gauss = 0, tcount = 0;
    uint64_t t_start = mach_absolute_time();

    // trace only the first calls so render logs stay usable
    static uint64_t g_traceCalls = 0;
    uint64_t callN = ++g_traceCalls;
#define R13TRACE(...) do { if (callN <= 3) lglog(__VA_ARGS__); } while (0)
    R13TRACE("R13[%llu] ENTER ctx=%p surface=%p opacity=%.2f scale=%.2f flag=%d",
             callN, ctx, surface, opacity, scale, (int)flag);

    auto *metalCtx = (uint8_t *)ctx;
    auto *surf     = (uint8_t *)surface;

    if (g_cmdBufOffset < 0) {
        lglog("CR13: command-buffer offset unresolved, skipping");
        return;
    }

    void *rawCmdBuf  = *(void **)(metalCtx + g_cmdBufOffset);
    void *rawOrigTex = g_sourceTextureOffset >= 0
        ? *(void **)(surf + g_sourceTextureOffset) : nullptr;

    if (!rawCmdBuf || !rawOrigTex) {
        lglog("CR13: early exit, cmdBuf=%p origTex=%p", rawCmdBuf, rawOrigTex);
        return;
    }

    __unsafe_unretained id<MTLCommandBuffer> cmdBuf  = (__bridge id<MTLCommandBuffer>)rawCmdBuf;
    __unsafe_unretained id<MTLTexture>       origTex = (__bridge id<MTLTexture>)rawOrigTex;

    __unsafe_unretained id<MTLDevice> device = origTex.device;
    if (!device) { lglog("CR13: origTex has no device, skip"); return; }

    uint64_t w = (uint64_t)origTex.width;
    uint64_t h = (uint64_t)origTex.height;
    if (w == 0 || h == 0) { lglog("CR13: zero dims, skip"); return; }
    R13TRACE("R13[%llu] cmdBuf=%p origTex=%p device=%p dims=%llux%llu", callN, rawCmdBuf, rawOrigTex, (__bridge void *)device, w, h);

    ensurePipeline(device);
    if (!g_shaderLibrary) { lglog("CR13: no shader library"); return; }

    ensureUniforms(device, w, h);
    if (!g_uniformsBuf) { lglog("CR13: no uniforms buf"); return; }
    updateUniformsForFrame(w, h);
    R13TRACE("R13[%llu] pipeline+uniforms ready", callN);

    LGUniforms lu = *(LGUniforms *)g_uniformsBuf.contents;
    uint32_t ftype = filter
        ? *(uint32_t *)((uint8_t *)filter + g_filterAtomOffset) : 0;
    bool darkTint = false;
    const LGHostParams *hp = lgHostParamsForAtom(ftype, &darkTint);
    float shortestF = fminf((float)w, (float)h);

    auto radiusIt = g_radiusRoutes.find(ftype);
    float radiusRatio = radiusIt != g_radiusRoutes.end()
        ? radiusIt->second.radiusRatio : hp->radiusRatio;
    lu.radius          = radiusRatio * shortestF;
    float pixelsPerPoint = fmaxf(0.1f, scale * 2.0f);
    float geometryPixelsPerPoint = pixelsPerPoint;
    lu.bezelWidth      = fminf(hp->bezelWidthPoints * pixelsPerPoint,
                               shortestF * 0.5f);
    lu.glassThickness     = hp->glassThickness;
    lu.refractionScale    = hp->refractionScale;
    lu.refractiveIndex    = hp->refractiveIndex;
    lu.dispersionStrength = hp->dispersionStrength;
    lu.tintColor          = darkTint ? simd_make_float4(hp->darkTintR, hp->darkTintG, hp->darkTintB, hp->darkTintStrength)
                                  : simd_make_float4(hp->tintR, hp->tintG, hp->tintB, hp->tintStrength);

    if (!strcmp(hp->prefPrefix, "Keyboard")) {
        static int keyboardGeometryLogs = 0;
        int logIndex = __sync_fetch_and_add(&keyboardGeometryLogs, 1);
        if (logIndex < 80) {
            bool routedRadius = radiusIt != g_radiusRoutes.end();
            lglog("keyboard-geometry[%d] atom=0x%x tex=%llux%llu dark=%d "
                  "route=%d routeHost=%d hostRatio=%.6f selectedRatio=%.6f "
                  "radius=%.3f bezelWidth=%.3fpt bezel=%.3f",
                  logIndex, ftype, w, h, darkTint, routedRadius,
                  routedRadius ? radiusIt->second.host : -1,
                  hp->radiusRatio, radiusRatio, lu.radius,
                  hp->bezelWidthPoints, lu.bezelWidth);
        }
    }

    lu.backdropZoom    = !strcmp(hp->prefPrefix, "PrefsSwitch") ? 0.75f : 1.0f;
    lu.shapeScale      = 1.0f;
    if (!strcmp(hp->prefPrefix, "TabBarSelection")) {
        bool zoomOnly = hp->refractionScale < 0.0f;
        if (zoomOnly) lu.refractionScale = -1.0f;
        LGLensRectSlot lens = {};
        if (LGLensRectRead(LGLensRectSlotTabBarSelection, &lens)) {
            lu.backdropZoom = zoomOnly ? 0.75f : 1.0f;
            lu.shapeScale   = 1.0f;
            lu.shapeOrigin  = simd_make_float2(lens.originXRatio * (float)w,
                                               lens.originYRatio * (float)h);
            lu.shapeSize    = simd_make_float2(lens.widthRatio  * (float)w,
                                               lens.heightRatio * (float)h);
            float shapeShortest = fminf(lu.shapeSize.x, lu.shapeSize.y);
            lu.radius = radiusRatio * shapeShortest;
            lu.bezelWidth = fminf(hp->bezelWidthPoints * pixelsPerPoint,
                                  shapeShortest * 0.5f);
        }
    }

    if (!strcmp(hp->prefPrefix, "PrefsSegment")) {
        lu.backdropZoom = 0.70f;
        LGLensRectSlot lens = {};
        if (LGLensRectRead(LGLensRectSlotPrefsSegment, &lens)) {
            lu.shapeScale  = 1.0f;
            lu.shapeOrigin = simd_make_float2(lens.originXRatio * (float)w,
                                              lens.originYRatio * (float)h);
            lu.shapeSize   = simd_make_float2(lens.widthRatio  * (float)w,
                                              lens.heightRatio * (float)h);
            float shapeShortest = fminf(lu.shapeSize.x, lu.shapeSize.y);
            lu.radius = radiusRatio * shapeShortest;
            lu.bezelWidth = fminf(hp->bezelWidthPoints * pixelsPerPoint,
                                  shapeShortest * 0.5f);
        } else {
            lu.shapeScale = 0.75f;
            float shapeShortest = shortestF * lu.shapeScale;
            lu.radius = radiusRatio * shapeShortest;
            lu.bezelWidth = fminf(hp->bezelWidthPoints * pixelsPerPoint,
                                  shapeShortest * 0.5f);
        }

    }

    if (!strcmp(hp->prefPrefix, "Keyboard")) {
        lu.useGlyphMask = 0.25f;
    } else if (!strcmp(hp->prefPrefix, "CoverSheet")) {

        lu.useGlyphMask = -1.f;
        float coverSheetCornerRadiusPoints = g_coverSheetCornerRadiusPoints;
        lu.radius = coverSheetCornerRadiusPoints * 2.0f;
        LGCoverSheetSharedState state = {};
        bool coverStateValid = LGCoverSheetReadSharedState(&state) && state.active;
        if (coverStateValid) {
            if (state.deviceOrientation == 2u) {

                lu.lensOrigin = simd_make_float2(0.0f, 0.0f);
                lu.useGlyphMask = -2.f;
            } else if (state.deviceOrientation == 3u) {

                lu.lensOrigin = simd_make_float2(0.0f, 0.0f);
                lu.useGlyphMask = -3.f;
            } else if (state.deviceOrientation == 4u) {

                lu.lensOrigin = simd_make_float2(
                    state.originXRatio * (float)h,
                    state.originYRatio * (float)w);
                lu.useGlyphMask = -4.f;
            } else {
                lu.lensOrigin = simd_make_float2(
                    state.originXRatio * (float)w,
                    state.originYRatio * (float)h);
            }
            float pixelsPerPoint = state.pixelsPerPoint;
            if (pixelsPerPoint >= 1.0f && pixelsPerPoint <= 4.0f) {
                lu.radius = coverSheetCornerRadiusPoints * pixelsPerPoint;
            }
        }
        if (coverStateValid && state.pixelsPerPoint >= 1.0f &&
            state.pixelsPerPoint <= 4.0f) {
            geometryPixelsPerPoint = state.pixelsPerPoint;
            lu.bezelWidth = fminf(hp->bezelWidthPoints * state.pixelsPerPoint,
                                  shortestF * 0.5f);
            static int sCoverBezelLogs = 0;
            if (__sync_fetch_and_add(&sCoverBezelLogs, 1) < 12) {
                lglog("coversheet-bezel width=%.2fpt ppp=%.2f px=%.2f",
                      hp->bezelWidthPoints, state.pixelsPerPoint, lu.bezelWidth);
            }
        }
        static uint32_t sLastCoverOrientation = UINT32_MAX;
        static int sInitialCoverStateLogs = 0;
        uint32_t previousOrientation = __sync_lock_test_and_set(
            &sLastCoverOrientation,
            coverStateValid ? state.deviceOrientation : UINT32_MAX);
        int stateLogIndex = __sync_fetch_and_add(&sInitialCoverStateLogs, 1);
        if (previousOrientation != sLastCoverOrientation || stateLogIndex < 12) {
            lglog("coversheet-state-read valid=%d active=%u orientation=%u "
                  "ratio={%.4f,%.4f} ppp=%.2f tex=%llux%llu "
                  "aux=%.1f lens={%.2f,%.2f} radius=%.2f",
                  coverStateValid, state.active, state.deviceOrientation,
                  state.originXRatio, state.originYRatio, state.pixelsPerPoint,
                  w, h, lu.useGlyphMask, lu.lensOrigin.x, lu.lensOrigin.y,
                  lu.radius);
        }
    }

    if (g_radiusRoutes.find(ftype) != g_radiusRoutes.end()) {
        static int sPrefsGeometryLogs = 0;
        if (__sync_fetch_and_add(&sPrefsGeometryLogs, 1) < 20) {
            lglog("prefs render atom=0x%x tex=%llux%llu ratio=%.4f radius=%.2f bezel=%.2f",
                  ftype, w, h, radiusRatio, lu.radius, lu.bezelWidth);
        }
    }

    R13TRACE("R13[%llu] before g_origGaussR13(%p)", callN, (void *)g_origGaussR13);
    if (g_inLegacyRender && g_origGaussR13Legacy) {
        g_origGaussR13Legacy(self, filter, layer, ctx, opacity, surface,
                            0.0f, g_legacyRenderOffset.x, g_legacyRenderOffset.y,
                            cm, shape, out);
    } else if (g_inLegacyRender && g_origGaussR14) {
        g_origGaussR14(self, filter, layer, ctx, opacity, surface,
                       0.0f, g_legacyRenderOffset, cm, shape, out);
    } else if (g_origGaussR13) {
        g_origGaussR13(self, filter, layer, ctx, opacity, surface,
                       0.0f, flag, cm, shape, out);
    }
    uint64_t t_afterGauss = mach_absolute_time();
    R13TRACE("R13[%llu] after g_origGaussR13", callN);

    rawCmdBuf = *(void **)(metalCtx + g_cmdBufOffset);
    cmdBuf = rawCmdBuf ? (__bridge id<MTLCommandBuffer>)rawCmdBuf : nil;
    uint8_t *destSurf = g_contextDestSurfaceOffset >= 0
        ? *(uint8_t **)(metalCtx + g_contextDestSurfaceOffset) : nullptr;

    bool plausibleDestSurf = (uintptr_t)destSurf >= 0x10000u;
    void *rawDestTex = (plausibleDestSurf && g_destinationTextureOffset >= 0)
        ? *(void **)(destSurf + g_destinationTextureOffset) : nullptr;
    __unsafe_unretained id<MTLTexture> destTex =
        rawDestTex ? (__bridge id<MTLTexture>)rawDestTex : nil;

    if (!cmdBuf || !destTex || destTex.device != device ||
        !destTex.width || !destTex.height ||
        !(destTex.usage & MTLTextureUsageRenderTarget)) {
        static int sBadDestinationLogs = 0;
        if (__sync_fetch_and_add(&sBadDestinationLogs, 1) < 20) {
            lglog("CR13: unusable CA destination atom=0x%x surf=%p tex=%p src=%llux%llu dst=%lux%lu usage=%lu; kept stock pass",
                  ftype, destSurf, rawDestTex, w, h,
                  (unsigned long)destTex.width, (unsigned long)destTex.height,
                  (unsigned long)destTex.usage);
        }
        return;
    }
    lu.outputResolution =
        simd_make_float2((float)destTex.width, (float)destTex.height);
    simd_float2 geometryScale = lu.outputResolution / lu.resolution;
    lu.shapeOrigin *= geometryScale;
    lu.shapeSize *= geometryScale;
    bool rotatedCover = lu.useGlyphMask == -3.0f || lu.useGlyphMask == -4.0f;
    lu.lensOrigin *= rotatedCover
        ? simd_make_float2(geometryScale.y, geometryScale.x) : geometryScale;
    lu.resolution = lu.outputResolution;

    id<MTLTexture> clockField = nil;
    bool editorClock = !strcmp(hp->typeName, kLGHostRegistry[LGHostIdentifierClockEditor].filterType);
    auto posterRoute = g_clockPosterRoutes.find(ftype);
    int posterSlot = posterRoute == g_clockPosterRoutes.end() ? -1 : posterRoute->second;
    uint64_t clockGeneration = 0, clockProducer = 0;
    if (!strcmp(hp->prefPrefix, "Clock")) {
        simd_float2 pointSize;
        uint32_t orientation = 1;
        clockField = lgClockFieldTexture(device, &clockGeneration, &clockProducer, &pointSize, &orientation, editorClock, posterSlot);
        lu.clockOrientation = orientation;
        lu.useGlyphMask = clockField ? 2.0f : 3.0f;
        lu.lensOrigin = pointSize;
    }
    lu.validMaxUV = simd_make_float2(1.0f, 1.0f);
    if (layer) {
        int32_t rect[4];
        void *renderLayer = nullptr;
        double b[4];
        if (lgSafeRead(surf + 0x20, rect, sizeof(rect)) &&
            lgSafeRead((uint8_t *)layer + 0x18, &renderLayer, sizeof(renderLayer)) &&
            lgSafeRead((uint8_t *)renderLayer + 0x40, b, sizeof(b)) &&
            b[2] > 0.0 && b[3] > 0.0 && rect[2] > 0 && rect[3] > 0) {
            float ex = (float)(b[2] * pixelsPerPoint);
            float ey = (float)(b[3] * pixelsPerPoint);
            if (g_clockPosterRoutes.find(ftype) != g_clockPosterRoutes.end()) {
                float posterPixelsPerPoint = lu.clockOrientation >= 3.0f
                    ? (float)rect[2] / (float)b[3] : (float)rect[3] / (float)b[3];
                ex = (float)b[2] * posterPixelsPerPoint;
                ey = (float)b[3] * posterPixelsPerPoint;
            }
            if (!strcmp(hp->prefPrefix, "Clock") && lu.clockOrientation >= 3.0f)
                std::swap(ex, ey);
            simd_float2 clockOrigin;
            bool haveClockOrigin = false;
            if (!strcmp(hp->prefPrefix, "Clock") && g_osMajorVersion == 16) {
                double m[16];
                bool valid = lgSafeRead((uint8_t *)layer + 0x88, m, sizeof(m));
                for (unsigned i = 0; valid && i < 16; i++) valid = isfinite(m[i]);
                if (valid && fabs(m[3]) < 1e-8 && fabs(m[7]) < 1e-8 &&
                    fabs(m[15] - 1.0) < 1e-8 &&
                    ((fabs(m[1]) < 1e-8 && fabs(m[4]) < 1e-8) ||
                     (fabs(m[0]) < 1e-8 && fabs(m[5]) < 1e-8))) {
                    double width = fabs(m[0]) * b[2] + fabs(m[4]) * b[3];
                    double height = fabs(m[1]) * b[2] + fabs(m[5]) * b[3];
                    if (width > 0.5 && height > 0.5 && width <= 32768 && height <= 32768) {
                        ex = (float)width;
                        ey = (float)height;
                        double x = m[0] * b[0] + m[4] * b[1] + m[12]
                            + fmin(0.0, m[0] * b[2]) + fmin(0.0, m[4] * b[3]);
                        double y = m[1] * b[0] + m[5] * b[1] + m[13]
                            + fmin(0.0, m[1] * b[2]) + fmin(0.0, m[5] * b[3]);
                        clockOrigin = simd_make_float2((float)(x - rect[0]), (float)(y - rect[1]));
                        haveClockOrigin = true;
                    }
                }
            }
            const float tol = 2.0f;
            bool clipX = (float)rect[2] < ex - tol;
            bool clipY = (float)rect[3] < ey - tol;
            if (!strcmp(hp->prefPrefix, "Clock")) {
                lu.shapeOrigin = haveClockOrigin ? clockOrigin : simd_make_float2(
                    (clipX && rect[0] == 0) ? (float)rect[2] - ex : 0.0f,
                    (clipY && rect[1] == 0) ? (float)rect[3] - ey : 0.0f);
                lu.shapeSize = simd_make_float2(ex, ey);
            }
            if (clipX)
                lu.validMaxUV.x = fminf(1.0f, ((float)rect[2] - 0.5f) / lu.resolution.x);
            if (clipY)
                lu.validMaxUV.y = fminf(1.0f, ((float)rect[3] - 0.5f) / lu.resolution.y);

            if (lu.shapeSize.x <= 0.5f && lu.shapeSize.y <= 0.5f && lu.useGlyphMask == 0.0f &&
                lu.shapeScale >= 0.999f && lu.backdropZoom == 1.0f) {
                float ox = (clipX && rect[0] == 0) ? (float)rect[2] - ex : 0.0f;
                float oy = (clipY && rect[1] == 0) ? (float)rect[3] - ey : 0.0f;
                bool sizeMismatch =
                    (lu.resolution.x > 1.3f * ex && lu.resolution.x > 1.5f * (float)rect[2]) ||
                    (lu.resolution.y > 1.3f * ey && lu.resolution.y > 1.5f * (float)rect[3]);
                if (sizeMismatch) {
                    if ((float)rect[2] < lu.resolution.x - 0.5f)
                        lu.validMaxUV.x = fminf(lu.validMaxUV.x, ((float)rect[2] - 0.5f) / lu.resolution.x);
                    if ((float)rect[3] < lu.resolution.y - 0.5f)
                        lu.validMaxUV.y = fminf(lu.validMaxUV.y, ((float)rect[3] - 0.5f) / lu.resolution.y);
                }
                if (ox < 0.0f || oy < 0.0f || sizeMismatch) {
                    lu.shapeOrigin = simd_make_float2(ox, oy);
                    lu.shapeSize   = simd_make_float2(ex, ey);
                    static unsigned sClipLogs = 0;
                    if (sClipLogs < 40 && __sync_fetch_and_add(&sClipLogs, 1) < 40)
                        lglog("EDGE-FIX atom=0x%x rect=[%d,%d %dx%d] expected=%.1fx%.1f origin=%.1f,%.1f",
                              ftype, rect[0], rect[1], rect[2], rect[3], ex, ey, ox, oy);
                }
            }
            static unsigned sClampLogs = 0;
            if ((clipX || clipY) && sClampLogs < 40 && __sync_fetch_and_add(&sClampLogs, 1) < 40)
                lglog("EDGE-CLAMP atom=0x%x rect=[%d,%d %dx%d] expected=%.1fx%.1f maxUV=%.3f,%.3f",
                      ftype, rect[0], rect[1], rect[2], rect[3], ex, ey,
                      lu.validMaxUV.x, lu.validMaxUV.y);
        }
    }
    if (!strcmp(hp->prefPrefix, "Clock")) {
        simd_float2 fieldSize = lu.shapeSize.x > 0.5f && lu.shapeSize.y > 0.5f
            ? lu.shapeSize : lu.resolution;
        if (lu.clockOrientation >= 3.0f) fieldSize = simd_make_float2(fieldSize.y, fieldSize.x);
        float pointScale = clockField ? fminf(fieldSize.x / lu.lensOrigin.x, fieldSize.y / lu.lensOrigin.y) : 1.0f;
        lu.glassThickness = hp->glassThickness;
        geometryPixelsPerPoint = pointScale;
    }
    float destinationShortest = fminf(lu.resolution.x, lu.resolution.y);
    float shapeShortest = lu.shapeSize.x > 0.5f && lu.shapeSize.y > 0.5f
        ? fminf(lu.shapeSize.x, lu.shapeSize.y) : destinationShortest * lu.shapeScale;
    if (lu.useGlyphMask >= 0.0f) lu.radius = radiusRatio * shapeShortest;
    lu.bezelWidth = fminf(hp->bezelWidthPoints * geometryPixelsPerPoint, shapeShortest * 0.5f);
    if (gLGBackboardDebugLogging && !strcmp(hp->prefPrefix, "Alerts")) {
        static os_unfair_lock alertGeometryLock = OS_UNFAIR_LOCK_INIT;
        static uint64_t lastSourceWidth, lastSourceHeight, lastDestinationWidth, lastDestinationHeight;
        static float lastScale, lastOpacity;
        static bool lastFlag;
        static unsigned alertGeometryLogs;
        os_unfair_lock_lock(&alertGeometryLock);
        bool changed = !alertGeometryLogs || lastSourceWidth != w || lastSourceHeight != h ||
            lastDestinationWidth != destTex.width || lastDestinationHeight != destTex.height ||
            fabsf(lastScale - scale) > 0.001f || fabsf(lastOpacity - opacity) > 0.01f || lastFlag != flag;
        bool shouldLog = changed && alertGeometryLogs < 24;
        if (shouldLog) {
            alertGeometryLogs++;
            lastSourceWidth = w; lastSourceHeight = h;
            lastDestinationWidth = destTex.width; lastDestinationHeight = destTex.height;
            lastScale = scale; lastOpacity = opacity; lastFlag = flag;
        }
        os_unfair_lock_unlock(&alertGeometryLock);
        if (shouldLog)
            lglog("alert-capture atom=0x%x layer=%p src=%llux%llu dst=%lux%lu scale=%.5f opacity=%.3f flag=%d sameTexture=%d legacy=%d offset=%.3f,%.3f",
                  ftype, layer, w, h, (unsigned long)destTex.width, (unsigned long)destTex.height,
                  scale, opacity, (int)flag, origTex == destTex, (int)g_inLegacyRender,
                  g_legacyRenderOffset.x, g_legacyRenderOffset.y);
    }

    os_unfair_lock_lock(&g_loggedRenderAtomsLock);
    bool firstSuccessfulAtom = g_loggedRenderAtoms.insert(ftype).second;
    os_unfair_lock_unlock(&g_loggedRenderAtomsLock);
    if (firstSuccessfulAtom) {
        lglog("render destination ready atom=0x%x host=%s src=%llux%llu dst=%lux%lu radius=%.2f bezel=%.2f aux=%.1f",
              ftype, hp->prefPrefix, w, h,
              (unsigned long)destTex.width, (unsigned long)destTex.height, lu.radius,
              lu.bezelWidth, lu.useGlyphMask);
    }
    lgLogEdgeGeometry(hp->prefPrefix, ftype, layer, surf, w, h,
                      (uint64_t)destTex.width, (uint64_t)destTex.height, scale);
    R13TRACE("R13[%llu] CA destination surf=%p tex=%p dims=%lux%lu",
             callN, destSurf, rawDestTex,
             (unsigned long)destTex.width, (unsigned long)destTex.height);

    if (!g_stopEncoders) { lglog("CR13: null stopEncoders"); return; }
    R13TRACE("R13[%llu] before stopEncoders(%p)", callN, (void *)g_stopEncoders);
    g_stopEncoders(ctx);
    uint64_t t_afterStop = mach_absolute_time();
    R13TRACE("R13[%llu] after stopEncoders, before encoder", callN);

    rawCmdBuf = *(void **)(metalCtx + g_cmdBufOffset);
    cmdBuf = rawCmdBuf ? (__bridge id<MTLCommandBuffer>)rawCmdBuf : nil;
    if (!cmdBuf) {
        lglog("CR13: command buffer unavailable after stopEncoders");
        return;
    }

    id<MTLTexture> glassSourceTexture = origTex;

    id<MTLRenderPipelineState> renderPipeline =
        renderPipelineForFormat(device, destTex.pixelFormat);
    if (!renderPipeline) {
        lglog("CR13: no render pipeline, kept stock pass");
        return;
    }

    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = destTex;
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cmdBuf renderCommandEncoderWithDescriptor:pass];
    if (!enc) { lglog("CR13: nil render encoder"); return; }
    [enc setRenderPipelineState:renderPipeline];
    [enc setFragmentTexture:glassSourceTexture atIndex:0];
    [enc setFragmentTexture:clockField ?: glassSourceTexture atIndex:1];
    [enc setFragmentBytes:&lu length:sizeof(lu) atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    if (clockField) {
        LGClockFieldHeader *mapping = posterSlot >= 0 ? LGClockPosterFieldMap(false, posterSlot)
            : editorClock ? LGClockEditorFieldMap(false) : LGClockFieldMap(false);
        if (mapping && __atomic_load_n(&mapping->producer, __ATOMIC_ACQUIRE) == clockProducer) {
            uint64_t consumed = __atomic_load_n(&mapping->consumedGeneration, __ATOMIC_RELAXED);
            while (consumed < clockGeneration && !__atomic_compare_exchange_n(&mapping->consumedGeneration,
                &consumed, clockGeneration, false, __ATOMIC_RELEASE, __ATOMIC_RELAXED)) {}
        }
    }

    uint64_t t_afterOurs = mach_absolute_time();
    if (gLGBackboardDebugLogging) {
        struct CaptureSample {
            uint64_t sourceWidth, sourceHeight, destinationWidth, destinationHeight;
            double timestamp;
            float scale, opacity;
            unsigned logs, frames;
            bool flag;
        };
        static CaptureSample samples[LGHostIdentifierCount + 1] = {};
        static os_unfair_lock captureSampleLock = OS_UNFAIR_LOCK_INIT;
        static mach_timebase_info_data_t captureTimebase = [] {
            mach_timebase_info_data_t info;
            mach_timebase_info(&info);
            return info;
        }();
        double millisecondsPerTick = (double)captureTimebase.numer / captureTimebase.denom / 1e6;
        double now = t_afterOurs * millisecondsPerTick;
        auto host = LGHostIdentifierForDefinition(LGHostDefinitionForPreferencePrefix(hp->prefPrefix));
        os_unfair_lock_lock(&captureSampleLock);
        CaptureSample &sample = samples[host];
        sample.frames++;
        bool changed = !sample.logs || sample.sourceWidth != w || sample.sourceHeight != h ||
            sample.destinationWidth != destTex.width || sample.destinationHeight != destTex.height ||
            fabsf(sample.scale - scale) > 0.001f || fabsf(sample.opacity - opacity) > 0.01f || sample.flag != flag;
        bool shouldLog = changed && sample.logs < 80 && (!sample.logs || now - sample.timestamp >= 100.0);
        unsigned frames = sample.frames;
        double elapsed = sample.logs ? now - sample.timestamp : 0.0;
        if (shouldLog) {
            sample = {w, h, destTex.width, destTex.height, now, scale, opacity, sample.logs + 1, 0, flag};
        }
        os_unfair_lock_unlock(&captureSampleLock);
        if (shouldLog)
            lglog("capture-motion host=%s atom=0x%x layer=%p src=%llux%llu dst=%lux%lu ratio=%.5f,%.5f scale=%.5f opacity=%.3f flag=%d srcTex=%p dstTex=%p storage=%lu,%lu frames=%u dt=%.1fms gauss=%.3fms stop=%.3fms glass=%.3fms radius=%.3f bezel=%.3f shape=%.3f,%.3f %.3fx%.3f aux=%.2f",
                  hp->prefPrefix, ftype, layer, w, h, (unsigned long)destTex.width, (unsigned long)destTex.height,
                  (double)w / destTex.width, (double)h / destTex.height, scale, opacity, (int)flag,
                  rawOrigTex, rawDestTex, (unsigned long)origTex.storageMode, (unsigned long)destTex.storageMode,
                  frames, elapsed, (t_afterGauss - t_start) * millisecondsPerTick,
                  (t_afterStop - t_afterGauss) * millisecondsPerTick,
                  (t_afterOurs - t_afterStop) * millisecondsPerTick,
                  lu.radius, lu.bezelWidth, lu.shapeOrigin.x, lu.shapeOrigin.y,
                  lu.shapeSize.x, lu.shapeSize.y, lu.useGlyphMask);
        if (host == LGHostIdentifierPrefsButton) {
            static void *burstLayer;
            static unsigned burstFrames;
            static double previousFrame;
            os_unfair_lock_lock(&captureSampleLock);
            if (!burstLayer && (w != destTex.width || h != destTex.height)) burstLayer = layer;
            bool burst = burstLayer == layer && burstFrames < 24;
            unsigned frame = burstFrames;
            double frameTime = previousFrame ? now - previousFrame : 0.0;
            if (burst) { burstFrames++; previousFrame = now; }
            os_unfair_lock_unlock(&captureSampleLock);
            if (burst)
                lglog("capture-burst frame=%u layer=%p atom=0x%x dt=%.3fms src=%llux%llu dst=%lux%lu srcTex=%p dstTex=%p alias=%d formats=%lu,%lu radius=%.3f bezel=%.3f refract=%.3f shape=%.3f,%.3f %.3fx%.3f cmd=%p cpu=%.3fms",
                      frame, layer, ftype, frameTime, w, h, (unsigned long)destTex.width,
                      (unsigned long)destTex.height, rawOrigTex, rawDestTex, origTex == destTex,
                      (unsigned long)origTex.pixelFormat, (unsigned long)destTex.pixelFormat,
                      lu.radius, lu.bezelWidth, lu.refractionScale, lu.shapeOrigin.x, lu.shapeOrigin.y,
                      lu.shapeSize.x, lu.shapeSize.y, rawCmdBuf,
                      (t_afterOurs - t_start) * millisecondsPerTick);
        }
    }
    R13TRACE("R13[%llu] after our compute dispatch", callN);

    R13TRACE("R13[%llu] DONE", callN);

    tsum_stop  += (t_afterStop  - t_afterGauss);
    tsum_ours  += (t_afterOurs  - t_afterStop);
    tsum_gauss += (t_afterGauss - t_start);
    tcount++;
    if (tcount >= 6000) {
        static mach_timebase_info_data_t tb = {0, 0};
        if (tb.denom == 0) mach_timebase_info(&tb);
        double scaleUs = (double)tb.numer / tb.denom / 1000.0;
        double avgStop  = (double)tsum_stop  / tcount * scaleUs;
        double avgOurs  = (double)tsum_ours  / tcount * scaleUs;
        double avgGauss = (double)tsum_gauss / tcount * scaleUs;
        double avgTotal = avgStop + avgOurs + avgGauss;
        lglog("timing (avg over %llu calls): stopEncoders=%.0fus  ourRender=%.0fus  gaussCall=%.0fus  total=%.0fus (%.2fms)",
              tcount, avgStop, avgOurs, avgGauss, avgTotal, avgTotal / 1000.0);
        tsum_stop = tsum_ours = tsum_gauss = 0;
        tcount = 0;
    }
#undef R13TRACE
}

// cloned descriptors must report non identity while hooked descriptors keep stock identity
static int identityStub(void *self, void *filter) {
    static bool identityLogged = false;
    if (!identityLogged) {
        identityLogged = true;
        lglog("identityStub: first call, CA is dispatching into our vtable (self=%p filter=%p)", self, filter);
    }
    return 0;
}

static bool lgIsCustomAtom(uint32_t atom) {
    os_unfair_lock_lock(&g_customAtomsLock);
    bool found = g_customAtoms.find(atom) != g_customAtoms.end();
    os_unfair_lock_unlock(&g_customAtomsLock);
    return found;
}

static uint64_t customEdgeInfo(void *self, void *filter, void *layer,
                                  void *ctx, void *bounds,
                                  simd_float2 *edge, bool *flag) {
    return g_origGaussEdgeInfo
        ? g_origGaussEdgeInfo(self, filter, layer, ctx, bounds, edge, flag)
        : 0;
}

static uint64_t gaussEdgeInfoHook(void *self, void *filter, void *layer,
                                        void *ctx, void *bounds,
                                        simd_float2 *edge, bool *flag) {
    return g_origGaussEdgeInfo
        ? g_origGaussEdgeInfo(self, filter, layer, ctx, bounds, edge, flag)
        : 0;
}

static void gaussRenderHook(void *self, void *filter, void *layer, void *ctx,
                                  float opacity, void *surface, float scale,
                                  bool flag, void *cm, void *shape, float *out) {
    uint32_t atom = filter
        ? *(uint32_t *)((uint8_t *)filter + g_filterAtomOffset) : 0;
    if (lgIsCustomAtom(atom)) {
        static int loggedCustomDispatch = 0;
        if (__sync_bool_compare_and_swap(&loggedCustomDispatch, 0, 1)) {
            lglog("hook: first custom render atom=0x%x self=%p filter=%p",
                  atom, self, filter);
        }
        CR13(self, filter, layer, ctx, opacity, surface,
                          scale, flag, cm, shape, out);
        return;
    }
    static int loggedStockDispatch = 0;
    if (__sync_bool_compare_and_swap(&loggedStockDispatch, 0, 1)) {
        lglog("hook: first stock Gaussian forwarded atom=0x%x self=%p filter=%p",
              atom, self, filter);
    }
    if (g_origGaussR13) {
        g_origGaussR13(self, filter, layer, ctx, opacity, surface,
                       scale, flag, cm, shape, out);
    }
}

static void gaussRender14Hook(void *self, void *filter, void *layer, void *ctx,
                                    float opacity, void *surface, float scale,
                                    simd_float2 offset, void *cm, void *shape,
                                    float *out) {
    uint32_t atom = filter
        ? *(uint32_t *)((uint8_t *)filter + g_filterAtomOffset) : 0;
    if (lgIsCustomAtom(atom)) {
        static int loggedCustomDispatch = 0;
        if (__sync_bool_compare_and_swap(&loggedCustomDispatch, 0, 1)) {
            lglog("hook: first iOS 14 custom render atom=0x%x self=%p filter=%p",
                  atom, self, filter);
        }
        g_inLegacyRender = true;
        g_legacyRenderOffset = offset;
        CR13(self, filter, layer, ctx, opacity, surface,
                          scale, false, cm, shape, out);
        g_inLegacyRender = false;
        return;
    }
    if (g_origGaussR14) {
        g_origGaussR14(self, filter, layer, ctx, opacity, surface,
                       scale, offset, cm, shape, out);
    }
}

static void gaussRender13LegacyHook(void *self, void *filter, void *layer, void *ctx,
                                   float opacity, void *surface, float scale,
                                   float offsetX, float offsetY, void *cm,
                                   void *shape, float *out) {
    uint32_t atom = filter
        ? *(uint32_t *)((uint8_t *)filter + g_filterAtomOffset) : 0;
    if (lgIsCustomAtom(atom)) {
        static int loggedCustomDispatch = 0;
        if (__sync_bool_compare_and_swap(&loggedCustomDispatch, 0, 1)) {
            lglog("hook: first iOS 13 custom render atom=0x%x self=%p filter=%p",
                  atom, self, filter);
        }
        g_inLegacyRender = true;
        g_legacyRenderOffset = simd_make_float2(offsetX, offsetY);
        CR13(self, filter, layer, ctx, opacity, surface,
             scale, false, cm, shape, out);
        g_inLegacyRender = false;
        return;
    }
    if (g_origGaussR13Legacy) {
        g_origGaussR13Legacy(self, filter, layer, ctx, opacity, surface,
                            scale, offsetX, offsetY, cm, shape, out);
    }
}

static int gaussIdentityHook(void *self, void *filter) {
    uint32_t atom = filter
        ? *(uint32_t *)((uint8_t *)filter + g_filterAtomOffset) : 0;
    if (lgIsCustomAtom(atom)) {
        static int loggedCustomIdentity = 0;
        if (__sync_bool_compare_and_swap(&loggedCustomIdentity, 0, 1)) {
            lglog("hook: first custom identity forced nonidentity atom=0x%x self=%p filter=%p",
                  atom, self, filter);
        }
        return 0;
    }
    return g_origGaussIdentity
        ? g_origGaussIdentity(self, filter)
        : 0;
}

static MSHookFunctionFn lgResolveHookFunction(void) {
    lglog("hook: resolving MSHookFunction");
    MSHookFunctionFn hook =
        (MSHookFunctionFn)dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (hook) {
        lglog("hook: resolved MSHookFunction from linked/default namespace");
        return hook;
    }

    static const char *candidates[] = {
        jbroot("/usr/lib/libellekit.dylib"),
        jbroot("/usr/lib/libsubstrate.dylib"),
        jbroot("/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"),
        "libellekit.dylib",
        "libsubstrate.dylib",
    };
    for (const char *path : candidates) {
        lglog("hook: trying backend %s", path);
        void *handle = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
        if (!handle) {
            lglog("hook: backend load failed %s: %s", path,
                  dlerror() ?: "unknown loader error");
            continue;
        }
        hook = (MSHookFunctionFn)dlsym(handle, "MSHookFunction");
        if (hook) {
            lglog("hook: resolved MSHookFunction from %s", path);
            return hook;
        }
    }
    lglog("hook: MSHookFunction unavailable (%s)", dlerror() ?: "no loader error");
    return nullptr;
}

static bool lgInstallGaussianHooks(void *identityEntry, void *edgeInfoEntry,
                                   void *renderEntry) {
    g_hookFunction = lgResolveHookFunction();
    if (!g_hookFunction) return false;

    void *identityTarget = LGSymStripCode(identityEntry);
    uint64_t identityFingerprint = lgGaussianIdentityFingerprint(identityTarget);
    LGGaussianIdentityState identityState = {};
    bool identityStateExists = access(LG_GAUSSIAN_IDENTITY_STATE_PATH, F_OK) == 0;
    if (identityStateExists) {
        g_skipGaussianIdentityHook = true;
        g_skipGaussianEdgeHook = true;
        g_skipGaussianRenderHook = true;
        if (lgReadGaussianIdentityState(&identityState)
            && identityState.mode == kLGGaussianIdentityProbe) {
            lgWriteGaussianIdentityState(identityFingerprint,
                                          kLGGaussianIdentityDisabled);
        }
        lglog("hook: identity probe failed previously; disabling identity hook (fingerprint=%llx)",
              (unsigned long long)identityFingerprint);
    } else {
        g_skipGaussianIdentityHook = false;
    }

    if (g_skipGaussianIdentityHook) {
        g_origGaussIdentity =
            (IdentityFn)LGSymMakeCallable(identityEntry);
        lglog("hook: skipping Gaussian identity hook after capability probe");
    } else {
        if (!lgWriteGaussianIdentityState(identityFingerprint,
                                          kLGGaussianIdentityProbe)) {
            g_skipGaussianIdentityHook = true;
            g_origGaussIdentity =
                (IdentityFn)LGSymMakeCallable(identityEntry);
            lglog("hook: identity probe state unavailable; skipping identity hook");
        } else {
            void *identityTrampoline = nullptr;
            void *identityReplacement =
                LGSymStripCode((void *)&gaussIdentityHook);
            lglog("hook: installing Gaussian identity target=%p replacement=%p",
                  identityTarget, identityReplacement);
            g_hookFunction(identityTarget, identityReplacement, &identityTrampoline);
            lgRemoveGaussianIdentityState();
            g_origGaussIdentity =
                (IdentityFn)LGSymMakeCallable(identityTrampoline);
        }
    }
    if (!g_origGaussIdentity) {
        lglog("hook: Gaussian identity trampoline unavailable");
        return false;
    }

    void *edgeTrampoline = nullptr;
    void *edgeTarget = LGSymStripCode(edgeInfoEntry);
    if (g_skipGaussianEdgeHook) {
        g_origGaussEdgeInfo = (EdgeInfoFn)LGSymMakeCallable(edgeInfoEntry);
        lglog("hook: skipping Gaussian edge-info hook after capability probe");
    } else if (!lgWriteGaussianIdentityState(
                   lgGaussianIdentityFingerprint(edgeTarget),
                   kLGGaussianHookProbe)) {
        g_skipGaussianEdgeHook = true;
        g_origGaussEdgeInfo = (EdgeInfoFn)LGSymMakeCallable(edgeInfoEntry);
        lglog("hook: edge-info probe state unavailable; skipping hook");
    } else {
        void *edgeReplacement = LGSymStripCode((void *)&gaussEdgeInfoHook);
        lglog("hook: installing Gaussian edge-info target=%p replacement=%p",
              edgeTarget, edgeReplacement);
        g_hookFunction(edgeTarget, edgeReplacement, &edgeTrampoline);
        lgRemoveGaussianIdentityState();
        g_origGaussEdgeInfo = (EdgeInfoFn)LGSymMakeCallable(edgeTrampoline);
    }
    if (!g_origGaussEdgeInfo) {
        lglog("hook: Gaussian edge-info trampoline unavailable");
        return false;
    }

    void *target = LGSymStripCode(renderEntry);
    void *trampoline = nullptr;
    if (g_skipGaussianRenderHook) {
        if (g_floatPairRenderABI)
            g_origGaussR13Legacy = (Render13LegacyFn)LGSymMakeCallable(renderEntry);
        else if (g_legacyRenderABI)
            g_origGaussR14 = (Render14Fn)LGSymMakeCallable(renderEntry);
        else
            g_origGaussR13 = (Render13Fn)LGSymMakeCallable(renderEntry);
        lglog("hook: skipping Gaussian render hook after capability probe");
    } else if (!lgWriteGaussianIdentityState(
                   lgGaussianIdentityFingerprint(target),
                   kLGGaussianHookProbe)) {
        g_skipGaussianRenderHook = true;
        if (g_floatPairRenderABI)
            g_origGaussR13Legacy = (Render13LegacyFn)LGSymMakeCallable(renderEntry);
        else if (g_legacyRenderABI)
            g_origGaussR14 = (Render14Fn)LGSymMakeCallable(renderEntry);
        else
            g_origGaussR13 = (Render13Fn)LGSymMakeCallable(renderEntry);
        lglog("hook: render probe state unavailable; skipping hook");
    } else {
        void *replacement = LGSymStripCode(g_floatPairRenderABI
            ? (void *)&gaussRender13LegacyHook
            : g_legacyRenderABI
            ? (void *)&gaussRender14Hook
            : (void *)&gaussRenderHook);
        lglog("hook: installing Gaussian render target=%p replacement=%p",
              target, replacement);
        g_hookFunction(target, replacement, &trampoline);
        lgRemoveGaussianIdentityState();
        if (g_floatPairRenderABI)
            g_origGaussR13Legacy = (Render13LegacyFn)LGSymMakeCallable(trampoline);
        else if (g_legacyRenderABI)
            g_origGaussR14 = (Render14Fn)LGSymMakeCallable(trampoline);
        else
            g_origGaussR13 = (Render13Fn)LGSymMakeCallable(trampoline);
    }
    lglog("hook: Gaussian trampolines identity=%p edge=%p renderRaw=%p render=%p ABI=%s",
          (void *)g_origGaussIdentity, (void *)g_origGaussEdgeInfo,
          trampoline,
          g_floatPairRenderABI ? (void *)g_origGaussR13Legacy
              : g_legacyRenderABI ? (void *)g_origGaussR14 : (void *)g_origGaussR13,
          g_floatPairRenderABI ? "float pair" : g_legacyRenderABI ? "Vec2" : "bool");
    return g_floatPairRenderABI ? g_origGaussR13Legacy != nullptr
         : g_legacyRenderABI ? g_origGaussR14 != nullptr
                             : g_origGaussR13 != nullptr;
}

static void lgRegisterCustomAtom(uint32_t atom, void *descriptor) {
    if (!atom || !descriptor) return;
    os_unfair_lock_lock(&g_customAtomsLock);
    bool inserted = g_customAtoms.insert(atom).second;
    os_unfair_lock_unlock(&g_customAtomsLock);
    if (inserted) g_addFilter(atom, descriptor);
}

static NSString *lgCustomRuleFilterID(NSString *ruleID) {
    NSMutableString *safeID = [NSMutableString stringWithCapacity:ruleID.length];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    for (NSUInteger index = 0; index < ruleID.length; index++) {
        unichar character = [ruleID characterAtIndex:index];
        unichar safeCharacter = [allowed characterIsMember:character] ? character : (unichar)'_';
        [safeID appendFormat:@"%C", safeCharacter];
    }
    return safeID;
}

static LGHostParams lgCustomRuleParams(NSDictionary *prefs, NSString *ruleID) {
    const LGHostDefinition *defaults = &kLGHostRegistry[LGHostIdentifierCustomViews];
    LGHostParams params = {
        defaults->filterType, defaults->preferencePrefix, 0,
        defaults->cornerRadiusRatio, defaults->bezelWidthPoints,
        defaults->glassThickness, defaults->refractionScale,
        defaults->refractiveIndex, defaults->dispersionStrength,
        0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f
    };
    simd_float4 tint;
    if (lgDecodeTintColor([NSString stringWithUTF8String:defaults->lightTintHex], &tint)) {
        params.tintR = tint.x; params.tintG = tint.y;
        params.tintB = tint.z; params.tintStrength = tint.w;
    }
    if (lgDecodeTintColor([NSString stringWithUTF8String:defaults->darkTintHex], &tint)) {
        params.darkTintR = tint.x; params.darkTintG = tint.y;
        params.darkTintB = tint.z; params.darkTintStrength = tint.w;
    }
    NSString *prefix = [NSString stringWithFormat:@"CustomViews.Rule.%@.", ruleID];
    NSNumber *value;
#define LG_CUSTOM_FLOAT(field, suffix) \
    value = prefs[[prefix stringByAppendingString:@suffix]]; \
    if ([value isKindOfClass:NSNumber.class]) params.field = value.floatValue
    LG_CUSTOM_FLOAT(bezelWidthPoints, "BezelWidth");
    LG_CUSTOM_FLOAT(glassThickness, "GlassThickness");
    LG_CUSTOM_FLOAT(refractionScale, "RefractionScale");
    LG_CUSTOM_FLOAT(refractiveIndex, "RefractiveIndex");
    LG_CUSTOM_FLOAT(dispersionStrength, "DispersionStrength");
#undef LG_CUSTOM_FLOAT
    value = prefs[[prefix stringByAppendingString:@"DispersionEnabled"]];
    if ([value isKindOfClass:NSNumber.class] && !value.boolValue)
        params.dispersionStrength = 0.0f;
    if (lgDecodeTintColor(prefs[[prefix stringByAppendingString:@"LightTintColor"]], &tint)) {
        params.tintR = tint.x; params.tintG = tint.y;
        params.tintB = tint.z; params.tintStrength = tint.w;
    }
    if (lgDecodeTintColor(prefs[[prefix stringByAppendingString:@"DarkTintColor"]], &tint)) {
        params.darkTintR = tint.x; params.darkTintG = tint.y;
        params.darkTintB = tint.z; params.darkTintStrength = tint.w;
    }
    return params;
}

static void lgRegisterDynamicRoute(NSString *name, LGHostParams params,
                                   float radiusRatio, bool dark, void *descriptor) {
    uint32_t atom = g_internAtom(name.UTF8String);
    if (!atom) return;
    os_unfair_lock_lock(&g_dynamicRoutesLock);
    g_dynamicRoutes[atom] = { params, radiusRatio, dark };
    os_unfair_lock_unlock(&g_dynamicRoutesLock);
    lgRegisterCustomAtom(atom, descriptor);
}

static void lgRegisterCustomRuleAtomsFromPrefs(void *descriptor) {
    if (!descriptor) return;
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:lgPrefsPath()];
    NSArray *ruleIDs = prefs[@"CustomViews.RuleIDs"];
    if (![ruleIDs isKindOfClass:NSArray.class]) return;
    int rules = 0;
    for (id value in ruleIDs) {
        if (![value isKindOfClass:NSString.class] || ![value length]) continue;
        NSString *ruleID = value;
        NSString *safeID = lgCustomRuleFilterID(ruleID);
        if (!safeID.length) continue;
        LGHostParams params = lgCustomRuleParams(prefs, ruleID);
        NSString *base = [@"dylv.liquidglass.custom." stringByAppendingString:safeID];
        for (NSString *suffix in @[@"", @".refresh", @".dark", @".dark.refresh"])
            lgRegisterDynamicRoute([base stringByAppendingString:suffix], params,
                                   params.radiusRatio, [suffix containsString:@".dark"], descriptor);
        for (int step = 0; step <= kDynamicRadiusSteps / 2; step++) {
            NSString *radius = [base stringByAppendingFormat:@".r%d", step];
            for (NSNumber *darkValue in @[@NO, @YES]) {
                NSString *name = darkValue.boolValue
                    ? [radius stringByAppendingString:@".dark"] : radius;
                lgRegisterDynamicRoute(name, params,
                                       (float)step / (float)kDynamicRadiusSteps,
                                       darkValue.boolValue, descriptor);
                lgRegisterDynamicRoute([name stringByAppendingString:@".refresh"], params,
                                       (float)step / (float)kDynamicRadiusSteps,
                                       darkValue.boolValue, descriptor);
            }
        }
        rules++;
    }
    lglog("custom view filters ready: %d rules", rules);
}

// registering before filter table exists breaks system blur, this became a tweak btw check out https://github.com/winaviation-tweaks/Blurless
static bool registerCustomFilter(void) {
    void **filterTableSlot = (void **)LGResolve_FilterTableSlot();
    if (!filterTableSlot) {
        lglog("registerCustomFilter: could not resolve filter_table, aborting (no fallback)");
        return false;
    }
    if (g_filterRegistered) return true; // idempotent

    void **gaussCtxSlot = (void **)LGResolve_GaussianCtxSlot();
    if (!gaussCtxSlot) {
        lglog("registerCustomFilter: could not resolve gaussian context, aborting (no fallback)");
        return false;
    }

    g_gaussCtxValue = LGSymStripData((void *)*gaussCtxSlot);
    lglog("registerCustomFilter: g_gaussCtxValue = %p (raw from %p)", g_gaussCtxValue, *gaussCtxSlot);
    void **gaussVtable = (void **)g_gaussCtxValue;
    if (!gaussVtable) {
        lglog("registerCustomFilter: gaussian vtable not found");
        return false;
    }
    lglog("registerCustomFilter: gaussian vtable @ %p", gaussVtable);

    int edgeInfoSlot =
        LGResolve_EdgeInfoVtableSlot((void * const *)gaussVtable,
                                     (int)kVtableSlots);
    if (edgeInfoSlot < 0 || edgeInfoSlot >= (int)kVtableSlots) {
        lglog("registerCustomFilter: could not resolve edge-info vtable slot (got %d), aborting",
              edgeInfoSlot);
        return false;
    }
    lglog("registerCustomFilter: edge-info vtable slot = %d", edgeInfoSlot);

    int renderSlot = LGResolve_RenderVtableSlot((void * const *)gaussVtable,
                                                (int)kVtableSlots);
    if (renderSlot < 0 && g_legacyRenderABI && edgeInfoSlot >= 3) {
        int candidate = edgeInfoSlot - 3;
        void *entry = LGSymStripCode(gaussVtable[candidate]);
        if (LGSymAddressInQuartzCoreImage(entry)) {
            renderSlot = candidate;
            lglog("registerCustomFilter: iOS 14 direct render fallback vtable[%d]=%p",
                  renderSlot, entry);
        }
    }
    if (renderSlot < 0 || renderSlot >= (int)kVtableSlots) {
        lglog("registerCustomFilter: could not resolve render vtable slot (got %d), aborting", renderSlot);
        return false;
    }
    lglog("registerCustomFilter: render vtable slot = %d", renderSlot);
    if (edgeInfoSlot == renderSlot) {
        lglog("registerCustomFilter: render and edge-info resolved to the same slot, aborting");
        return false;
    }

    if (g_useHookPath && !g_gaussianHooksInstalled) {
        if (!lgInstallGaussianHooks(gaussVtable[0],
                                    gaussVtable[edgeInfoSlot],
                                    gaussVtable[renderSlot])) {
            lglog("registerCustomFilter: Gaussian hooks install failed");
            return false;
        }
        g_gaussianHooksInstalled = true;
        lglog("registerCustomFilter: Gaussian hooks installed before filter registration");
    }

    if (!*filterTableSlot) {
        lglog("registerCustomFilter: filter_table null, retrying in 250ms");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                       ^{ registerCustomFilter(); });
        return false;
    }

    if (!g_internAtom || !g_addFilter) {
        lglog("registerCustomFilter: internAtom=%p addFilter=%p, aborting",
              (void *)g_internAtom, (void *)g_addFilter);
        return false;
    }
    uint32_t atomId    = g_internAtom(kCustomFilterTypeName);
    uint32_t gaussAtom = g_internAtom("gaussianBlur");
    lglog("registerCustomFilter: atom('%s')=0x%x  gaussian=0x%x  collision=%s",
          kCustomFilterTypeName, atomId, gaussAtom,
          atomId == gaussAtom ? "YES-BAD" : "no");

    void *registrationDescriptor = nullptr;
    if (g_useHookPath) {
        if (!g_gaussianHooksInstalled) {
            lglog("registerCustomFilter: Gaussian hooks unexpectedly missing");
            return false;
        }
        registrationDescriptor = gaussCtxSlot;
    } else {
        g_origGaussR13 = (Render13Fn)LGSymMakeCallable(gaussVtable[renderSlot]);
        g_origGaussEdgeInfo =
            (EdgeInfoFn)LGSymMakeCallable(gaussVtable[edgeInfoSlot]);
        lglog("registerCustomFilter: g_origGaussR13 = %p", (void *)g_origGaussR13);
        lglog("registerCustomFilter: g_origGaussEdgeInfo = %p",
              (void *)g_origGaussEdgeInfo);
        if (!g_origGaussR13 || !g_origGaussEdgeInfo) {
            lglog("registerCustomFilter: Gaussian callable resolution failed");
            return false;
        }

        g_customVtable = (void **)mmap(NULL, kVtableSlots * sizeof(void *),
                                       PROT_READ | PROT_WRITE,
                                       MAP_ANON | MAP_PRIVATE, -1, 0);
        if (g_customVtable == MAP_FAILED) {
            lglog("registerCustomFilter: vtable mmap failed errno=%d", errno);
            g_customVtable = nullptr;
            return false;
        }
        memcpy(g_customVtable, gaussVtable, kVtableSlots * sizeof(void *));
        g_customVtable[0]          = LGSymStripCode((void *)&identityStub);
        g_customVtable[edgeInfoSlot] =
            LGSymStripCode((void *)&customEdgeInfo);
        g_customVtable[renderSlot] = LGSymStripCode((void *)&CR13);

        g_customCtx = mmap(NULL, 256, PROT_READ | PROT_WRITE,
                           MAP_ANON | MAP_PRIVATE, -1, 0);
        if (g_customCtx == MAP_FAILED) {
            lglog("registerCustomFilter: ctx mmap failed errno=%d", errno);
            munmap(g_customVtable, kVtableSlots * sizeof(void *));
            g_customVtable = nullptr;
            g_customCtx    = nullptr;
            return false;
        }
        *(void **)g_customCtx = g_customVtable;
        registrationDescriptor = g_customCtx;
    }

    g_registrationDescriptor = registrationDescriptor;
    lgStartPrefsObserver();

    g_hostParams[0].atom = atomId;
    lgRegisterCustomAtom(atomId, registrationDescriptor);
    NSString *rootRefreshName = [[NSString stringWithUTF8String:kHostDefaults[0].typeName]
        stringByAppendingString:@".refresh"];
    uint32_t rootRefreshAtom = g_internAtom(rootRefreshName.UTF8String);
    if (rootRefreshAtom) {
        g_refreshRoutes[rootRefreshAtom] = { 0, false };
        lgRegisterCustomAtom(rootRefreshAtom, registrationDescriptor);
    }
    for (int i = 1; i < kHostCount; i++) {
        uint32_t a = g_internAtom(kHostDefaults[i].typeName);
        g_hostParams[i].atom = a;
        if (a && a != atomId) lgRegisterCustomAtom(a, registrationDescriptor);
        NSString *refreshName = [[NSString stringWithUTF8String:kHostDefaults[i].typeName]
            stringByAppendingString:@".refresh"];
        uint32_t refreshAtom = g_internAtom(refreshName.UTF8String);
        if (refreshAtom) {
            g_refreshRoutes[refreshAtom] = { i, false };
            lgRegisterCustomAtom(refreshAtom, registrationDescriptor);
        }
        NSString *darkName = [[NSString stringWithUTF8String:kHostDefaults[i].typeName] stringByAppendingString:@".dark"];
        uint32_t da = g_internAtom(darkName.UTF8String);
        g_darkAtoms[i] = da;
        if (da && da != a) lgRegisterCustomAtom(da, registrationDescriptor);
        NSString *darkRefreshName = [darkName stringByAppendingString:@".refresh"];
        uint32_t darkRefreshAtom = g_internAtom(darkRefreshName.UTF8String);
        if (darkRefreshAtom) {
            g_refreshRoutes[darkRefreshAtom] = { i, true };
            lgRegisterCustomAtom(darkRefreshAtom, registrationDescriptor);
        }
        if (lgUsesDynamicRadiusRoute(i)) {
            for (int step = 0; step <= kDynamicRadiusSteps / 2; step++) {
                NSString *radiusName = [[NSString stringWithUTF8String:kHostDefaults[i].typeName]
                    stringByAppendingFormat:@".r%d", step];
                uint32_t ra = g_internAtom(radiusName.UTF8String);
                if (ra) {
                    g_radiusRoutes[ra] = { i, (float)step / (float)kDynamicRadiusSteps, false };
                    lgRegisterCustomAtom(ra, registrationDescriptor);
                    NSString *radiusRefreshName = [radiusName stringByAppendingString:@".refresh"];
                    uint32_t radiusRefreshAtom = g_internAtom(radiusRefreshName.UTF8String);
                    if (radiusRefreshAtom) {
                        g_radiusRoutes[radiusRefreshAtom] =
                            { i, (float)step / (float)kDynamicRadiusSteps, false };
                        lgRegisterCustomAtom(radiusRefreshAtom, registrationDescriptor);
                    }
                }
                NSString *darkRadiusName = [radiusName stringByAppendingString:@".dark"];
                uint32_t rda = g_internAtom(darkRadiusName.UTF8String);
                if (rda) {
                    g_radiusRoutes[rda] = { i, (float)step / (float)kDynamicRadiusSteps, true };
                    lgRegisterCustomAtom(rda, registrationDescriptor);
                    NSString *darkRadiusRefreshName =
                        [darkRadiusName stringByAppendingString:@".refresh"];
                    uint32_t darkRadiusRefreshAtom =
                        g_internAtom(darkRadiusRefreshName.UTF8String);
                    if (darkRadiusRefreshAtom) {
                        g_radiusRoutes[darkRadiusRefreshAtom] =
                            { i, (float)step / (float)kDynamicRadiusSteps, true };
                        lgRegisterCustomAtom(darkRadiusRefreshAtom, registrationDescriptor);
                    }
                }
            }
        }
    }
    for (unsigned slot = 0; slot < LG_CLOCK_POSTER_SLOTS; slot++) {
        for (NSString *suffix in @[@"", @".refresh", @".dark", @".dark.refresh"]) {
            NSString *name = [NSString stringWithFormat:@"%s.poster%u%@",
                kHostDefaults[LGHostIdentifierClockEditor].typeName, slot, suffix];
            uint32_t atom = g_internAtom(name.UTF8String);
            if (!atom) continue;
            g_refreshRoutes[atom] = { LGHostIdentifierClockEditor, [suffix containsString:@".dark"] };
            g_clockPosterRoutes[atom] = slot;
            lgRegisterCustomAtom(atom, registrationDescriptor);
        }
    }
    LGHostParams zoomParams = kHostDefaults[LGHostIdentifierTabBarSelection];
    zoomParams.refractionScale = -1.0f;
    NSString *zoomBase = [[NSString stringWithUTF8String:zoomParams.typeName] stringByAppendingString:@".zoom"];
    for (int step = -1; step <= kDynamicRadiusSteps / 2; step++) {
        NSString *name = step < 0 ? zoomBase : [zoomBase stringByAppendingFormat:@".r%d", step];
        float radius = step < 0 ? zoomParams.radiusRatio : (float)step / (float)kDynamicRadiusSteps;
        for (NSNumber *dark in @[@NO, @YES]) {
            NSString *variant = dark.boolValue ? [name stringByAppendingString:@".dark"] : name;
            lgRegisterDynamicRoute(variant, zoomParams, radius, dark.boolValue, registrationDescriptor);
            lgRegisterDynamicRoute([variant stringByAppendingString:@".refresh"], zoomParams,
                                   radius, dark.boolValue, registrationDescriptor);
        }
    }
    lgRegisterCustomRuleAtomsFromPrefs(registrationDescriptor);

    g_filterRegistered = true;
    lglog("registerCustomFilter: done mode=%s descriptor=%p renderSlot=%d atom=0x%x hosts=%d",
          g_useHookPath ? "hook" : "clone", registrationDescriptor,
          renderSlot, atomId, kHostCount);

    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        kLGParametersReloadedNote, NULL, NULL, true);
    lglog("registerCustomFilter: registration-ready notification posted");
    return true;
}

__attribute__((constructor))
static void tweakInit(void) {
    @autoreleasepool {
    lgClearAccessibilityFiles();
    if (lgShouldEnterSafeMode()) return;
    {
        NSDictionary *bootPrefs =
            [NSDictionary dictionaryWithContentsOfFile:lgPrefsPath()];
        NSNumber *debugLogging = bootPrefs[@"Debug.Logging.Enabled"];
        gLGBackboardDebugLogging = [debugLogging isKindOfClass:NSNumber.class]
            ? debugLogging.boolValue : false;
    }
    if (gLGBackboardDebugLogging) {
        FILE *lf = fopen(LG_LOG_PATH, "w"); if (lf) fclose(lf);
    }

    NSOperatingSystemVersion osv = NSProcessInfo.processInfo.operatingSystemVersion;
    g_skipGaussianIdentityHook = false;
    g_skipGaussianEdgeHook = false;
    g_skipGaussianRenderHook = false;
    g_osMajorVersion = osv.majorVersion;
    g_legacyRenderABI = osv.majorVersion <= 14;
    g_floatPairRenderABI = osv.majorVersion == 13;
    lglog("===== LiquidGlass (backboardd) on iOS %ld.%ld.%ld =====",
          (long)osv.majorVersion, (long)osv.minorVersion, (long)osv.patchVersion);

    g_filterAtomOffset = osv.majorVersion <= 14 ? 0x14 : 0x18;

    g_sourceTextureOffset = osv.majorVersion >= 17 ? 0x60 : 0x58;
    g_destinationTextureOffset = osv.majorVersion >= 17 ? 0x60 : 0x58;
    if (osv.majorVersion == 13) {
        g_sourceTextureOffset = 0x60;
        g_destinationTextureOffset = 0x60;
        g_contextDestSurfaceOffset = 0xf0;
    } else if (osv.majorVersion == 16)
        g_contextDestSurfaceOffset = 0x110;
    else if (osv.majorVersion == 15 || osv.majorVersion >= 18)
        g_contextDestSurfaceOffset = 0x108;
    else
        g_contextDestSurfaceOffset = 0xf8;
    lglog("init: QuartzCore layout filterAtom=%#lx sourceTexture=%#lx destinationTexture=%#lx contextDestination=%#lx",
          (long)g_filterAtomOffset,
          (long)g_sourceTextureOffset, (long)g_destinationTextureOffset,
          (long)g_contextDestSurfaceOffset);

    g_useHookPath = kIsPACSlice || g_legacyRenderABI || osv.majorVersion >= 17 ||
        access(kForceHookPath, F_OK) == 0;
    lglog("init: architecture=%s render registration=%s%s",
          kIsPACSlice ? "arm64e/PAC" : "arm64/non-PAC",
          g_useHookPath ? "genuine-descriptor hook" : "cloned descriptor",
          (!kIsPACSlice && g_useHookPath) ? " (forced by marker)" : "");
    if (!LGSymResolverInit()) {
        lglog("init: LGSymResolverInit failed, QuartzCore not loaded yet?");
        return;
    }

    void *stopEnc = logResolveResult("stop_encoders", LGResolve_StopEncoders());
    void *internA = logResolveResult("CAInternAtomWithCString", LGResolve_CAInternAtomWithCString());
    void *addF    = logResolveResult("add_filter", LGResolve_AddFilter());

    // scanned call targets need fresh pac signatures on arm64e
    g_stopEncoders = (StopEncodersFn)LGSymMakeCallable(stopEnc);
    g_internAtom   = (InternAtomFn)LGSymMakeCallable(internA);
    g_addFilter    = (AddFilterFn)LGSymMakeCallable(addF);

    lglog("init: stopEncoders=%p internAtom=%p addFilter=%p", stopEnc, internA, addF);

    if (!stopEnc || !internA || !addF) {
        lglog("init: required symbol(s) unresolved on this build, not activating (no fallback)");
        return;
    }

    g_cmdBufOffset = LGResolve_MetalCmdBufOffset();
    if (g_cmdBufOffset < 0)
        lglog("init: command-buffer offset unresolved, filter registers but custom render pass is skipped");
    else
        lglog("init: MetalContext command-buffer offset = %#lx", (long)g_cmdBufOffset);

    g_renderPipelines =
        new std::unordered_map<NSUInteger, id<MTLRenderPipelineState>>();
    registerCustomFilter();

    lglog("ready");
    }
}
