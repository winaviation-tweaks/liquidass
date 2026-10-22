#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <math.h>

#define LG_CLOCK_FIELD_MAGIC 0x4c474446u
#define LG_CLOCK_FIELD_CAPACITY (1024u * 1024u * sizeof(float))
#define LG_CLOCK_POSTER_SLOTS 16

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint64_t sequence;
    uint64_t producer;
    uint64_t generation;
    uint64_t consumedGeneration;
    uint32_t width;
    uint32_t height;
    float pointWidth;
    float pointHeight;
    uint32_t orientation;
} LGClockFieldHeader;

#ifdef __cplusplus
extern "C" {
#endif
LGClockFieldHeader *LGClockEditorFieldMap(bool create);
LGClockFieldHeader *LGClockPosterFieldMap(bool create, unsigned slot);
#ifdef __cplusplus
}
#endif

static inline LGClockFieldHeader *LGClockFieldMap(bool create) {
    static LGClockFieldHeader *mapping;
    if (mapping) return mapping;
    const char *path = "/var/mobile/Library/Accessibility/liquidglass-clock-field.bin";
    int descriptor = open(path, O_RDWR | O_CLOEXEC | O_NOFOLLOW | (create ? O_CREAT : 0), 0600);
    if (descriptor < 0) return NULL;
    struct stat info;
    size_t length = sizeof(LGClockFieldHeader) + LG_CLOCK_FIELD_CAPACITY;
    if (fstat(descriptor, &info) || !S_ISREG(info.st_mode) ||
        (create && info.st_uid != getuid()) ||
        (create && ftruncate(descriptor, (off_t)length)) ||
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

static inline bool LGClockFieldValid(const LGClockFieldHeader *header) {
    return header->magic == LG_CLOCK_FIELD_MAGIC && header->version == 2 &&
        header->producer && header->generation && header->width && header->height &&
        header->width <= 1024 && header->height <= 1024 &&
        (uint64_t)header->width * header->height * sizeof(float) <= LG_CLOCK_FIELD_CAPACITY &&
        isfinite(header->pointWidth) && isfinite(header->pointHeight) &&
        header->pointWidth > 0 && header->pointHeight > 0 &&
        (header->orientation >= 1 && header->orientation <= 4) &&
        header->pointWidth <= 2048 && header->pointHeight <= 2048;
}
