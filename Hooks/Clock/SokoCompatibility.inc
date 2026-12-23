#import <dlfcn.h>
#import <mach-o/dyld.h>
#include <string.h>

static BOOL LGClockSokoLoaded(void) {
    return NSClassFromString(@"SokoDockCoordinator") || NSClassFromString(@"SokoPosterLayout");
}

static BOOL (*gLGClockSokoBottomLayout)(NSDictionary *);
static void (*gLGClockSokoRefreshDockSoon)(void);
static BOOL (*gLGClockSokoCanSwipe)(id, SEL, id);
static BOOL LGClockSokoCanSwipe(id self, SEL selector, id controller) {
    return !lgHostEnabled(@"Clock") && gLGClockSokoCanSwipe(self, selector, controller);
}
static BOOL LGClockSokoBottomLayout(NSDictionary *info) {
    if (!lgHostEnabled(@"Clock")) return gLGClockSokoBottomLayout(info);
    return ![LGClockValidatedWidgetPosition(info[LGClockPosterWidgetPositionKey]) boolValue];
}

static BOOL LGClockSokoClockEnabled(void) {
    return lgHostEnabled(@"Clock");
}

static void LGClockInstallSokoBridge(void) {
    static BOOL installed;
    if (installed) return;
    Class coordinator = NSClassFromString(@"SokoDockCoordinator");
    const char *path = coordinator ? class_getImageName(coordinator) : NULL;
    if (!path) return;
    void *handle = dlopen(path, RTLD_NOW | RTLD_NOLOAD);
    if (!handle) return;
    void *bottom = dlsym(handle, "SokoLiquidAssUserInfoUsesBottomLayout");
    void *enabled = dlsym(handle, "SokoLiquidAssClockEnabled");
    void (*hookFunction)(void *, void *, void **) = dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (bottom && enabled && hookFunction) {
        hookFunction(bottom, (void *)&LGClockSokoBottomLayout, (void **)&gLGClockSokoBottomLayout);
        hookFunction(enabled, (void *)&LGClockSokoClockEnabled, NULL);
        gLGClockSokoRefreshDockSoon = dlsym(handle, "SokoRefreshDockSoon");
        Class layout = NSClassFromString(@"SokoPosterLayout");
        SEL swipe = NSSelectorFromString(@"canSwipeEditingSceneViewController:");
        Method method = class_getClassMethod(layout, swipe);
        if (method) {
            gLGClockSokoCanSwipe = (BOOL (*)(id, SEL, id))method_getImplementation(method);
            method_setImplementation(method, (IMP)LGClockSokoCanSwipe);
        }
        installed = YES;
        LGLog(@"[ClockPoster] Soko loaded; delegating saved widget layout");
    }
    dlclose(handle);
}

static void LGClockSokoImageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info image = {};
    if (!dladdr(header, &image) || !image.dli_fname || !strstr(image.dli_fname, "/Soko.dylib")) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        LGClockInstallSokoBridge();
        if (LGClockSokoLoaded()) {
            LGClockRefreshSavedWidgets();
            if (gLGClockSokoRefreshDockSoon) gLGClockSokoRefreshDockSoon();
        }
    });
}
