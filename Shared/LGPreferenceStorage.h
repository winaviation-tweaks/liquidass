#pragma once
#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#import <stdlib.h>

#if __has_include(<roothide.h>)
#import <roothide.h>
#else
#ifndef jbroot
#define jbroot(path) (path)
#endif
#endif

static inline NSString *LGPreferencesPath(void) {
#if TARGET_OS_SIMULATOR
    const char *directory = getenv("SIMULATOR_SHARED_RESOURCES_DIRECTORY");
    NSString *root = directory ? [NSString stringWithUTF8String:directory] : NSHomeDirectory();
    return [root stringByAppendingPathComponent:@"Library/Preferences/dylv.liquidassprefs.plist"];
#else
    return jbroot(@"/var/mobile/Library/Preferences/dylv.liquidassprefs.plist");
#endif
}
