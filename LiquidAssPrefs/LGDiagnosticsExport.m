#import "../Shared/LGSharedDefs.h"
#import "LGPrefs.h"
#import <sys/sysctl.h>
#import <mach/machine.h>
#import <dlfcn.h>
#import <string.h>
#ifndef LG_PACKAGE_VERSION
#define LG_PACKAGE_VERSION @""
#endif

static NSString *LGSysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || !size) return @"unknown";
    char *value = calloc(1, size);
    NSString *result = sysctlbyname(name, value, &size, NULL, 0) == 0 ? @(value) : @"unknown";
    free(value);
    return result;
}

static NSURL *LGGitHubIssueURL(void) {
    NSString *model = NSProcessInfo.processInfo.environment[@"SIMULATOR_MODEL_IDENTIFIER"] ?: LGSysctlString("hw.machine");
    cpu_subtype_t subtype = 0;
    size_t size = sizeof(subtype);
    sysctlbyname("hw.cpusubtype", &subtype, &size, NULL, 0);
#if TARGET_OS_SIMULATOR
    NSString *arch = @"x86_64 (simulator)";
#else
    NSString *arch = (subtype & ~CPU_SUBTYPE_MASK) == CPU_SUBTYPE_ARM64E ? @"arm64e" : @"arm64";
#endif
    Dl_info info = {};
    NSString *bundlePath = dladdr((const void *)&LGGitHubIssueURL, &info) && info.dli_fname ? @(info.dli_fname) : @"";
    NSString *scheme = [bundlePath containsString:@"/.jbroot-"] ? @"roothide"
        : [bundlePath hasPrefix:@"/var/jb/"] || [bundlePath hasPrefix:@"/private/preboot/"] ? @"rootless"
        : [bundlePath hasPrefix:@"/opt/simject/"] ? @"simulator" : @"rootful";
    NSString *version = LG_PACKAGE_VERSION;
    NSString *body = [NSString stringWithFormat:
        @"### What happened\n\n\n### Steps to reproduce\n\n\n"
        @"### Logs\n<!-- Drag, upload or link the exported liquidass log or LiquidAss-Diagnostics.zip here -->\n\n\n"
        @"### Environment\n- Liquid (Gl)ass: %@\n- iOS: %@ (%@)\n- Device: %@\n- Architecture: %@\n- Jailbreak type: %@\n",
        version.length ? version : @"unknown", UIDevice.currentDevice.systemVersion, LGSysctlString("kern.osversion"),
        model, arch, scheme];
    NSURLComponents *components = [NSURLComponents componentsWithString:@"https://github.com/winaviation-tweaks/liquidass/issues/new"];
    components.queryItems = @[ [NSURLQueryItem queryItemWithName:@"body" value:body] ];
    return components.URL;
}

static void LGExportInfoAlert(UIViewController *controller, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LGLocalized(@"prefs.misc.export_logs.title")
                                                                    message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LGLocalized(@"alert.ok") style:UIAlertActionStyleDefault handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
}

static void LGOfferGitHubReport(UIViewController *controller) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LGLocalized(@"prefs.export_logs.report.title")
                                                                    message:LGLocalized(@"prefs.export_logs.report.message")
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LGLocalized(@"prefs.export_logs.report.cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:LGLocalized(@"prefs.export_logs.report.open") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [UIApplication.sharedApplication openURL:LGGitHubIssueURL() options:@{} completionHandler:nil];
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

static NSDictionary *LGCrashJSON(NSData *data) {
    if (!data.length) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [json isKindOfClass:NSDictionary.class] ? json : nil;
}

static BOOL LGIsLiquidAssCrashImage(id name) {
    if (![name isKindOfClass:NSString.class]) return NO;
    NSString *fileName = [name lastPathComponent];
    for (NSString *dylib in @[ @"liquidass.dylib", @"LiquidAssBackboardd.dylib", @"LiquidAssRWB.dylib", @"LiquidAssSettings.dylib" ]) {
        if ([fileName caseInsensitiveCompare:dylib] == NSOrderedSame) return YES;
    }
    return NO;
}

static BOOL LGCrashStackContainsLiquidAss(id frames, NSArray *images) {
    if (![frames isKindOfClass:NSArray.class]) return NO;
    for (id frame in frames) {
        if (![frame isKindOfClass:NSDictionary.class]) continue;
        id index = frame[@"imageIndex"];
        if (![index isKindOfClass:NSNumber.class] || [index unsignedIntegerValue] >= images.count) continue;
        id image = images[[index unsignedIntegerValue]];
        if (![image isKindOfClass:NSDictionary.class]) continue;
        if (LGIsLiquidAssCrashImage(image[@"name"]) || LGIsLiquidAssCrashImage(image[@"path"])) return YES;
    }
    return NO;
}

static BOOL LGJSONCrashContainsLiquidAss(NSDictionary *body) {
    NSArray *images = body[@"usedImages"];
    if (![images isKindOfClass:NSArray.class]) return NO;
    if (LGCrashStackContainsLiquidAss(body[@"lastExceptionBacktrace"], images)) return YES;

    NSArray *threads = body[@"threads"];
    if (![threads isKindOfClass:NSArray.class]) return NO;
    id faultingThread = body[@"faultingThread"];
    for (NSUInteger index = 0; index < threads.count; index++) {
        id thread = threads[index];
        if (![thread isKindOfClass:NSDictionary.class]) continue;
        id triggered = thread[@"triggered"];
        BOOL faulting = [faultingThread isKindOfClass:NSNumber.class] && [faultingThread unsignedIntegerValue] == index;
        if (!faulting && !([triggered isKindOfClass:NSNumber.class] && [triggered boolValue])) continue;
        if (LGCrashStackContainsLiquidAss(thread[@"frames"], images)) return YES;
    }
    return NO;
}

static BOOL LGTextCrashContainsLiquidAss(NSArray<NSString *> *lines) {
    static NSRegularExpression *framePattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        framePattern = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\d+\\s+(\\S+)\\s+0[xX][0-9a-fA-F]+\\b" options:0 error:nil];
    });
    BOOL inCrashStack = NO;
    for (NSString *line in lines) {
        if ([line hasPrefix:@"Last Exception Backtrace:"] || ([line hasPrefix:@"Thread "] && [line containsString:@" Crashed:"])) {
            inCrashStack = YES;
        } else if (inCrashStack && [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) {
            NSTextCheckingResult *frame = [framePattern firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
            inCrashStack = frame != nil;
            if (frame && LGIsLiquidAssCrashImage([line substringWithRange:[frame rangeAtIndex:1]])) return YES;
        }
    }
    return NO;
}

static NSString *LGLiquidAssCrashIdentifier(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data.length) return nil;

    const char *bytes = data.bytes;
    const char *newline = memchr(bytes, '\n', data.length);
    NSDictionary *header = newline ? LGCrashJSON([data subdataWithRange:NSMakeRange(0, newline - bytes)]) : nil;
    id headerBugType = header[@"bug_type"];
    if (headerBugType && ![@[ @"109", @"309" ] containsObject:[headerBugType description]]) return nil;
    NSUInteger bodyOffset = header ? newline - bytes + 1 : 0;
    NSDictionary *body = LGCrashJSON(bodyOffset ? [data subdataWithRange:NSMakeRange(bodyOffset, data.length - bodyOffset)] : data);
    id bugType = body[@"bug_type"] ?: headerBugType;
    if (bugType && ![@[ @"109", @"309" ] containsObject:[bugType description]]) return nil;

    id incidentID = body[@"incident"] ?: (header ?: body)[@"incident_id"];
    if (body) {
        if (!LGJSONCrashContainsLiquidAss(body)) return nil;
    } else {
        NSString *text = [[NSString alloc] initWithBytes:bytes + bodyOffset length:data.length - bodyOffset encoding:NSISOLatin1StringEncoding];
        NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
        if (!LGTextCrashContainsLiquidAss(lines)) return nil;
        for (NSString *line in lines) {
            if (![line hasPrefix:@"Incident Identifier:"]) continue;
            incidentID = [[line substringFromIndex:@"Incident Identifier:".length] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            break;
        }
    }
    if ([incidentID isKindOfClass:NSString.class] && [incidentID length]) return [incidentID lowercaseString];
    return path;
}

static NSArray<NSString *> *LGLiquidAssCrashPaths(NSArray<NSString *> *roots) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *root in roots) {
        for (NSString *name in [manager enumeratorAtPath:root]) {
            @autoreleasepool {
                if (![@[ @"ips", @"crash" ] containsObject:name.pathExtension.lowercaseString]) continue;
                NSString *path = [[root stringByAppendingPathComponent:name] stringByResolvingSymlinksInPath];
                if (![[manager attributesOfItemAtPath:path error:nil][NSFileType] isEqualToString:NSFileTypeRegular]) continue;
                NSString *identifier = LGLiquidAssCrashIdentifier(path);
                if (!identifier || [seen containsObject:identifier]) continue;
                [seen addObject:identifier];
                [paths addObject:path];
            }
        }
    }
    return paths;
}

static NSArray<NSString *> *LGDiagnosticsPaths(void) {
    NSArray *roots = @[ @"/var/mobile/Library/Logs/CrashReporter", @"/var/mobile/Library/Logs/DiagnosticReports", @"/Library/Logs/CrashReporter" ];
    NSMutableOrderedSet<NSString *> *paths = [NSMutableOrderedSet orderedSetWithArray:LGLiquidAssCrashPaths(roots)];
    NSArray *logNames = @[ @"lg-sim-backboardd.log", @"lg-sim-backboardd.log.previous", @"lg-backboardd.log", @"lg-backboardd.log.previous", @"lg-springboard.log", @"lg-springboard.log.previous", @"liquidglass.log", @"lg-quickactions.log" ];
    NSFileManager *manager = NSFileManager.defaultManager;
    for (NSString *directory in @[ @LG_ACCESSIBILITY_ROOT, @"/tmp", NSTemporaryDirectory() ]) {
        for (NSString *name in logNames) {
            NSString *path = [[directory stringByAppendingPathComponent:name] stringByResolvingSymlinksInPath];
            NSDictionary *attributes = [manager attributesOfItemAtPath:path error:nil];
            if ([attributes[NSFileType] isEqualToString:NSFileTypeRegular] && [attributes[NSFileSize] unsignedLongLongValue] && [manager isReadableFileAtPath:path]) [paths addObject:path];
        }
    }
    return paths.array;
}

static NSURL *LGArchiveDiagnostics(NSArray<NSString *> *paths, NSURL *temporary, NSError **error) {
    if (!paths.count) return nil;
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *directory = [temporary URLByAppendingPathComponent:@"Logs" isDirectory:YES];
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    NSUInteger copied = 0;
    for (NSString *path in paths) {
        NSString *name = path.lastPathComponent;
        NSURL *destination = [directory URLByAppendingPathComponent:name];
        NSUInteger suffix = 2;
        while ([manager fileExistsAtPath:destination.path]) {
            destination = [directory URLByAppendingPathComponent:[NSString stringWithFormat:@"%lu-%@", (unsigned long)suffix++, name]];
        }
        NSError *copyError = nil;
        if (![manager copyItemAtURL:[NSURL fileURLWithPath:path] toURL:destination error:&copyError]) {
            if (![manager fileExistsAtPath:path]) continue;
            *error = copyError;
            return nil;
        }
        copied++;
    }
    if (!copied) return nil;

    NSURL *archive = [temporary URLByAppendingPathComponent:@"LiquidAss-Diagnostics.zip"];
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    __block NSError *copyError = nil;
    __block BOOL archived = NO;
    [coordinator coordinateReadingItemAtURL:directory options:NSFileCoordinatorReadingForUploading error:error byAccessor:^(NSURL *zipURL) {
        archived = [manager copyItemAtURL:zipURL toURL:archive error:&copyError];
    }];
    if (copyError) *error = copyError;
    return archived && !*error ? archive : nil;
}

void LGPresentDiagnosticsExport(UIViewController *controller, UIView *sourceView, void (^completion)(void)) {
    BOOL sourceInteractionEnabled = sourceView.userInteractionEnabled;
    sourceView.userInteractionEnabled = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURL *temporary = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSError *error = nil;
        NSURL *archive = LGArchiveDiagnostics(LGDiagnosticsPaths(), temporary, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            sourceView.userInteractionEnabled = sourceInteractionEnabled;
            NSFileManager *manager = NSFileManager.defaultManager;
            if (!controller.viewIfLoaded.window || controller.presentedViewController || !archive) {
                [manager removeItemAtURL:temporary error:nil];
                if (controller.viewIfLoaded.window && !controller.presentedViewController) {
                    LGExportInfoAlert(controller, error.localizedDescription ?: LGLocalized(@"prefs.export_logs.none"));
                }
                if (completion) completion();
                return;
            }

            UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[ archive ] applicationActivities:nil];
            activity.excludedActivityTypes = @[ UIActivityTypeCopyToPasteboard ];
            UIView *anchor = sourceView.window ? sourceView : controller.view;
            activity.popoverPresentationController.sourceView = anchor;
            activity.popoverPresentationController.sourceRect = anchor == sourceView ? anchor.bounds : CGRectMake(CGRectGetMidX(anchor.bounds), CGRectGetMidY(anchor.bounds), 1, 1);
            activity.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *activityError) {
                [manager removeItemAtURL:temporary error:nil];
                if (completed) dispatch_async(dispatch_get_main_queue(), ^{
                    if (controller.viewIfLoaded.window && !controller.presentedViewController) LGOfferGitHubReport(controller);
                });
            };
            [controller presentViewController:activity animated:YES completion:nil];
            if (completion) completion();
        });
    });
}
