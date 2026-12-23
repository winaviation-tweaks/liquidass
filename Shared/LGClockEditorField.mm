#import "LGSharedDefs.h"
#import <Foundation/Foundation.h>
#import <dlfcn.h>

#if __has_include(<roothide.h>)
#import <roothide.h>
#else
#define jbroot(path) (path)
#endif

static bool LGClockEditorApplyProfile(void) {
#if TARGET_OS_SIMULATOR
    return true;
#else
    static bool granted;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *paths[] = {
            jbroot("/usr/lib/libsandy.dylib"),
            "/var/jb/usr/lib/libsandy.dylib",
            "/usr/lib/libsandy.dylib"
        };
        void *library = NULL;
        for (const char *path : paths) {
            library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
            if (library) break;
        }
        int (*applyProfile)(const char *) = library
            ? (int (*)(const char *))dlsym(library, "libSandy_applyProfile") : NULL;
        int result = applyProfile ? applyProfile("dylv.liquidass.clock-editor") : -1;
        granted = result == 0;
        if (!granted) NSLog(@"[ClockEditor] libSandy profile failed: %d", result);
    });
    return granted;
#endif
}

static int LGClockOpenField(const char *path, bool create) {
    int flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW;
#if TARGET_OS_SIMULATOR
    if (create) flags |= O_CREAT;
#endif
    return open(path, flags, 0600);
}

// owns the descriptor
static void *LGClockMapField(int descriptor, size_t length, bool create) {
    struct stat info;
    bool valid = !fstat(descriptor, &info) && S_ISREG(info.st_mode) && info.st_uid == getuid() &&
        !(info.st_mode & 0077) &&
        (create ? !ftruncate(descriptor, (off_t)length) : info.st_size == (off_t)length);
#if !TARGET_OS_SIMULATOR
    valid = valid && fcntl(descriptor, F_SETPROTECTIONCLASS, 4) >= 0;
#endif
    void *bytes = valid
        ? mmap(NULL, length, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0) : MAP_FAILED;
    close(descriptor);
    return bytes == MAP_FAILED ? NULL : bytes;
}

static const size_t kLGClockFieldLength = sizeof(LGClockFieldHeader) + LG_CLOCK_FIELD_CAPACITY;

LGClockFieldHeader *LGClockEditorFieldMap(bool create) {
    static void *mapping;
    if (mapping) return (LGClockFieldHeader *)mapping;
    if (create && !LGClockEditorApplyProfile()) return NULL;
    int descriptor = LGClockOpenField(LG_ACCESSIBILITY_ROOT "/liquidglass-clock-editor-field.bin", create);
    if (descriptor < 0) {
        NSLog(@"[ClockEditor] cannot open shared field: %d", errno);
        return NULL;
    }
    mapping = LGClockMapField(descriptor, kLGClockFieldLength, create);
    return (LGClockFieldHeader *)mapping;
}

LGClockFieldHeader *LGClockPosterFieldMap(bool create, unsigned slot) {
    if (slot >= LG_CLOCK_POSTER_SLOTS) return NULL;
    static void *mapping;
    if (!mapping) {
        if (create && !LGClockEditorApplyProfile()) return NULL;
        int descriptor = LGClockOpenField(LG_ACCESSIBILITY_ROOT "/liquidglass-clock-poster-fields.bin", create);
        if (descriptor < 0) return NULL;
        mapping = LGClockMapField(descriptor, kLGClockFieldLength * LG_CLOCK_POSTER_SLOTS, create);
        if (!mapping) return NULL;
    }
    return (LGClockFieldHeader *)((char *)mapping + kLGClockFieldLength * slot);
}
