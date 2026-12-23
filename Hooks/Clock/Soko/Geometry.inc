// Adapted from Soko (GPLv3); see NOTICES.md in project root.
// Combined work licensed under CC BY-NC 4.0

NSString *const LGClockSavedDockGeometryDidChangeNotification = @"dylv.liquidass.clock.saved.dock.geometry";

NSString *const LGClockSavedActiveBottomLayoutDidChangeNotification = @"dylv.liquidass.clock.saved.dock.active.bottom";


static const double kLGClockSavedInsetScale = 64.0;

static CGFloat gLGClockSavedBottomInset = NAN;
static BOOL gLGClockSavedActiveBottom;


static BOOL gLGClockSavedLoaded;

static void (^gLGClockSavedObserver)(void);

static int LGClockSavedToken(NSString *name) {
	static NSMutableDictionary<NSString *, NSNumber *> *tokens;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		tokens = [NSMutableDictionary dictionary];
	});

	@synchronized(tokens) {
		NSNumber *token = tokens[name];
		if (!token) {
			int value = NOTIFY_TOKEN_INVALID;
			if (notify_register_check(name.UTF8String, &value) != NOTIFY_STATUS_OK) return NOTIFY_TOKEN_INVALID;

			token = @(value);
			tokens[name] = token;
		}
		return token.intValue;
	}
}

static uint64_t LGClockSavedReadState(NSString *name) {
	int token = LGClockSavedToken(name);
	uint64_t state = 0;
	if (token == NOTIFY_TOKEN_INVALID || notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 0;

	return state;
}

static void LGClockSavedWriteState(NSString *name, uint64_t state) {
	int token = LGClockSavedToken(name);
	if (token == NOTIFY_TOKEN_INVALID || notify_set_state(token, state) != NOTIFY_STATUS_OK) return;

	notify_post(name.UTF8String);
}

static uint64_t LGClockSavedEncodeInset(CGFloat inset) {
	if (!isfinite(inset) || inset < 0.0) return 0;

	return (uint64_t)llround(inset * kLGClockSavedInsetScale) + 1;
}

static void LGClockSavedLoadIfNeeded(void) {
	if (!gLGClockSavedLoaded) LGClockSavedDockGeometryReload();
}

static void LGClockSavedPublishFlag(BOOL *storage, BOOL value, NSString *name) {
	LGClockSavedLoadIfNeeded();
	if (*storage == value) return;

	*storage = value;
	LGClockSavedWriteState(name, value ? 1 : 0);
}

void LGClockSavedDockGeometryReload(void) {
	uint64_t inset = LGClockSavedReadState(LGClockSavedDockGeometryDidChangeNotification);
	gLGClockSavedBottomInset = inset ? (CGFloat)((double)(inset - 1) / kLGClockSavedInsetScale) : NAN;

	gLGClockSavedActiveBottom = LGClockSavedReadState(LGClockSavedActiveBottomLayoutDidChangeNotification) != 0;


	gLGClockSavedLoaded = YES;
}

static void LGClockSavedDockGeometryDidChange(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
	dispatch_async(dispatch_get_main_queue(), ^{
		LGClockSavedDockGeometryReload();
		if (gLGClockSavedObserver) gLGClockSavedObserver();
	});
}

void LGClockSavedDockGeometryObserve(void (^handler)(void)) {
	gLGClockSavedObserver = [handler copy];

	NSArray<NSString *> *names = @[
		LGClockSavedDockGeometryDidChangeNotification,

		LGClockSavedActiveBottomLayoutDidChangeNotification,

	];

	CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
	for (NSString *name in names) {
		CFNotificationCenterAddObserver(darwin, NULL, LGClockSavedDockGeometryDidChange, (__bridge CFStringRef)name, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
	}
}

void LGClockSavedDockGeometryPublishBottomInset(CGFloat inset) {
	LGClockSavedLoadIfNeeded();

	uint64_t state = LGClockSavedEncodeInset(inset);
	if (state == LGClockSavedEncodeInset(gLGClockSavedBottomInset)) return;

	gLGClockSavedBottomInset = state ? inset : NAN;
	LGClockSavedWriteState(LGClockSavedDockGeometryDidChangeNotification, state);
}

CGFloat LGClockSavedDockGeometryBottomInset(void) {
	LGClockSavedLoadIfNeeded();
	return gLGClockSavedBottomInset;
}

void LGClockSavedDockPublishActiveUsesBottomLayout(BOOL usesBottomLayout) {
	LGClockSavedPublishFlag(&gLGClockSavedActiveBottom, usesBottomLayout, LGClockSavedActiveBottomLayoutDidChangeNotification);
}

BOOL LGClockSavedDockActiveUsesBottomLayout(void) {
	LGClockSavedLoadIfNeeded();
	return gLGClockSavedActiveBottom;
}
