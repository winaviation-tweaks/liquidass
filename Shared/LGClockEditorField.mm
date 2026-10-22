#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import "LGClockField.h"

#if __has_include(<roothide.h>)
#import <roothide.h>
#else
#define jbroot(path) (path)
#endif

static bool LGClockEditorApplyProfile(void) {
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
}

LGClockFieldHeader *LGClockEditorFieldMap(bool create) {
    static LGClockFieldHeader *mapping;
    if (mapping) return mapping;
    if (create && !LGClockEditorApplyProfile()) return NULL;
    const char *path = "/var/mobile/Library/Accessibility/liquidglass-clock-editor-field.bin";
    size_t length = sizeof(LGClockFieldHeader) + LG_CLOCK_FIELD_CAPACITY;
    int descriptor = open(path, O_RDWR | O_CLOEXEC | O_NOFOLLOW);
    if (descriptor < 0) {
        NSLog(@"[ClockEditor] cannot open shared field: %d", errno);
        return NULL;
    }
    struct stat info;
    if (fstat(descriptor, &info) || !S_ISREG(info.st_mode) || info.st_uid != getuid() ||
        (info.st_mode & 0077) || (create && ftruncate(descriptor, (off_t)length)) ||
        (!create && info.st_size != (off_t)length)) {
        close(descriptor);
        return NULL;
    }
    void *bytes = mmap(NULL, length, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0);
    close(descriptor);
    if (bytes == MAP_FAILED) return NULL;
    mapping = (LGClockFieldHeader *)bytes;
    return mapping;
}

LGClockFieldHeader *LGClockPosterFieldMap(bool create, unsigned slot) {
    if (slot >= LG_CLOCK_POSTER_SLOTS) return NULL;
    static void *mapping;
    size_t stride = sizeof(LGClockFieldHeader) + LG_CLOCK_FIELD_CAPACITY;
    if (!mapping) {
        if (create && !LGClockEditorApplyProfile()) return NULL;
        size_t length = stride * LG_CLOCK_POSTER_SLOTS;
        int descriptor = open("/var/mobile/Library/Accessibility/liquidglass-clock-poster-fields.bin",
            O_RDWR | O_CLOEXEC | O_NOFOLLOW);
        if (descriptor < 0) return NULL;
        struct stat info;
        if (fstat(descriptor, &info) || !S_ISREG(info.st_mode) || info.st_uid != getuid() ||
            (info.st_mode & 0077) || (create && ftruncate(descriptor, (off_t)length)) ||
            (!create && info.st_size != (off_t)length)) {
            close(descriptor);
            return NULL;
        }
        void *bytes = mmap(NULL, length, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0);
        close(descriptor);
        if (bytes == MAP_FAILED) return NULL;
        mapping = bytes;
    }
    return (LGClockFieldHeader *)((char *)mapping + stride * slot);
}
