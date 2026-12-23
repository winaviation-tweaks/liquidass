// timelines sampled from native iOS 26 artwork transitions (thanks 34306 for the remote vphone :D)
static void LGClockArtworkProgress(BOOL compact, CFTimeInterval elapsed,
                                   CGFloat *root, CGFloat *shape, CGFloat *date) {
    static const double enter[][4] = {
        {0.000000000, 0.000000000, 0.000000000, 0.000000000},
        {0.009363375, 0.000000000, 0.000000000, 0.000000000},
        {0.043736625, 0.015981463, 0.000000000, 0.004874014},
        {0.077176250, 0.112511625, 0.010344976, 0.025868133},
        {0.092218042, 0.177475280, 0.032670636, 0.040611826},
        {0.108690208, 0.246589033, 0.052381106, 0.062201735},
        {0.127335167, 0.316461215, 0.077194660, 0.088022806},
        {0.144637375, 0.384751456, 0.105690364, 0.118148506},
        {0.157547708, 0.449908094, 0.139882894, 0.143674701},
        {0.176436042, 0.510965042, 0.178089757, 0.185763270},
        {0.192601792, 0.567385385, 0.221189204, 0.226520926},
        {0.210655917, 0.618941610, 0.269207391, 0.277301133},
        {0.225917375, 0.665624450, 0.321275799, 0.324791044},
        {0.245235208, 0.707574062, 0.379113330, 0.391391128},
        {0.258902625, 0.745028482, 0.440879042, 0.442987204},
        {0.279145958, 0.778285482, 0.507230262, 0.526786149},
        {0.291858542, 0.807674695, 0.580072343, 0.584071338},
        {0.311805708, 0.833537622, 0.654022743, 0.682229638},
        {0.325414417, 0.856213607, 0.732706281, 0.755153179},
        {0.344818000, 0.876030322, 0.820162157, 0.868202865},
        {0.358469500, 0.893297613, 0.902168768, 0.954879880},
        {0.374038375, 0.908303830, 1.000000000, 0.999991417},
        {0.390961000, 0.921313969, 1.000000000, 1.000000000},
        {0.410713083, 0.932569106, 1.000000000, 1.000000000},
        {0.425821500, 0.942286721, 1.000000000, 1.000000000},
        {0.441878458, 0.950661636, 1.000000000, 1.000000000},
        {0.457160375, 0.957867334, 1.000000000, 1.000000000},
        {0.475489958, 0.964057503, 1.000000000, 1.000000000},
        {0.490580250, 0.969367683, 1.000000000, 1.000000000},
        {0.507082458, 0.973916942, 1.000000000, 1.000000000},
        {0.525649208, 0.977809514, 1.000000000, 1.000000000},
        {0.540981583, 0.981136360, 1.000000000, 1.000000000},
        {0.560603083, 0.983976640, 1.000000000, 1.000000000},
        {0.576278417, 0.986399068, 1.000000000, 1.000000000},
        {0.591675833, 0.988463162, 1.000000000, 1.000000000},
        {0.611237000, 0.990220358, 1.000000000, 1.000000000},
        {0.626513458, 0.991715029, 1.000000000, 1.000000000},
        {0.643331042, 0.992985387, 1.000000000, 1.000000000},
        {0.658701125, 0.994064283, 1.000000000, 1.000000000},
        {0.675354542, 0.994979923, 1.000000000, 1.000000000},
        {0.689692833, 0.995756485, 1.000000000, 1.000000000},
        {0.708129167, 0.996414671, 1.000000000, 1.000000000},
        {0.723793625, 0.996972186, 1.000000000, 1.000000000},
        {0.739843542, 0.997444153, 1.000000000, 1.000000000},
        {0.756832042, 0.997843478, 1.000000000, 1.000000000},
        {0.772506083, 0.998181163, 1.000000000, 1.000000000},
        {0.790502917, 0.998466578, 1.000000000, 1.000000000},
        {0.808126875, 0.998707697, 1.000000000, 1.000000000},
        {0.824899667, 0.998911301, 1.000000000, 1.000000000},
        {0.840905292, 0.999083150, 1.000000000, 1.000000000},
        {0.856055458, 0.999228136, 1.000000000, 1.000000000},
        {0.873058083, 0.999350407, 1.000000000, 1.000000000},
        {0.890263417, 1.000000000, 1.000000000, 1.000000000},
    };
    static const double leave[][4] = {
        {0.000000000, 0.000000000, 0.000000000, 0.000000000},
        {0.009230000, 0.000000000, 0.000000000, 0.000000000},
        {0.026728166, 0.000000000, 0.000000000, 0.000073486},
        {0.049224791, 0.048440879, 0.000000000, 0.004519567},
        {0.065238625, 0.155155805, 0.001178021, 0.012289912},
        {0.080193708, 0.281597829, 0.005395819, 0.022979122},
        {0.100693333, 0.520699839, 0.016005178, 0.042915531},
        {0.113300291, 0.520699839, 0.028753183, 0.058224611},
        {0.133395125, 0.700901969, 0.044754305, 0.089180924},
        {0.146663500, 0.700901969, 0.065426119, 0.110104375},
        {0.166874791, 0.821025554, 0.087344706, 0.149787858},
        {0.179633000, 0.821025554, 0.110827042, 0.178234667},
        {0.200059875, 0.895948217, 0.135396319, 0.229267806},
        {0.213181166, 0.895948217, 0.170840283, 0.265805602},
        {0.230795916, 0.921313968, 0.213425455, 0.319884390},
        {0.247200958, 0.940765351, 0.258811400, 0.375315577},
        {0.267333041, 0.966814783, 0.308302684, 0.451119959},
        {0.280467958, 0.966814783, 0.364527190, 0.504738748},
        {0.300900625, 0.981641552, 0.427400651, 0.596465886},
        {0.313857125, 0.981641552, 0.499833861, 0.659827769},
        {0.333433875, 0.989946840, 0.579637316, 0.763980269},
        {0.348961333, 0.989946840, 0.668968292, 0.854655147},
        {0.365953958, 0.994540911, 0.768560855, 0.961938322},
        {0.380375458, 0.994540911, 0.879796445, 0.999991417},
        {0.396505291, 0.995988101, 1.000000000, 1.000000000},
        {0.411103041, 0.997056414, 1.000000000, 1.000000000},
        {0.427354583, 0.997843478, 1.000000000, 1.000000000},
        {0.443701916, 0.998422284, 1.000000000, 1.000000000},
        {0.459521375, 0.998847226, 1.000000000, 1.000000000},
        {0.477487625, 0.999158725, 1.000000000, 1.000000000},
        {0.492192500, 0.999386741, 1.000000000, 1.000000000},
        {0.511500791, 1.000000000, 1.000000000, 1.000000000},
    };
    const double (*samples)[4] = compact ? enter : leave;
    NSUInteger count = compact ? sizeof(enter) / sizeof(enter[0]) : sizeof(leave) / sizeof(leave[0]);
    NSUInteger i = 1;
    while (i + 1 < count && elapsed > samples[i][0]) ++i;
    CGFloat p = MIN(1.0, MAX(0.0, (elapsed - samples[i - 1][0]) / (samples[i][0] - samples[i - 1][0])));
    *root = samples[i - 1][1] + p * (samples[i][1] - samples[i - 1][1]);
    *shape = samples[i - 1][2] + p * (samples[i][2] - samples[i - 1][2]);
    *date = samples[i - 1][3] + p * (samples[i][3] - samples[i - 1][3]);
}

static const char *LGClockArtworkNotification = "dylv.liquidass.clock.artwork-visible";
static BOOL gLGClockArtworkVisible;
static void *kLGClockArtworkStateKey = &kLGClockArtworkStateKey;

static void LGClockPublishArtworkVisibility(BOOL visible) {
    static int token = -1;
    if (token < 0 && notify_register_check(LGClockArtworkNotification, &token) != NOTIFY_STATUS_OK) return;
    uint64_t previous = 0;
    if (notify_get_state(token, &previous) != NOTIFY_STATUS_OK || previous != (uint64_t)visible) {
        if (notify_set_state(token, visible) == NOTIFY_STATUS_OK) notify_post(LGClockArtworkNotification);
    }
}

@interface LGClockArtworkState : NSObject
@property (nonatomic, weak) UIView *subtitle;
@property (nonatomic) CGAffineTransform dateTransform;
@property (nonatomic) CGRect dateRestBounds;
@property (nonatomic) CGPoint dateRestCenter;
@property (nonatomic) BOOL hasDateRestGeometry;
@property (nonatomic) CGFloat expandedHeight;
@property (nonatomic) CGFloat root, shape, date, fromRoot, fromShape, fromDate;
@property (nonatomic) CFTimeInterval began;
@property (nonatomic) BOOL compact, animating, solidApplied;
- (void)log:(NSString *)event;
- (void)captureRestGeometryIfNeeded;
- (void)update:(BOOL)compact;
- (void)restoreDate;
@end

@implementation LGClockArtworkState
- (void)log:(NSString *)event {
    if (!LGDebugLoggingEnabled()) return;
    UIView *subtitle = self.subtitle;
    LGLog(@"[ClockArtworkDate] %@ compact=%d visible=%d animating=%d progress={root=%.3f shape=%.3f date=%.3f} subtitle=%p transform=%@ frame=%@",
        event, self.compact, gLGClockArtworkVisible, self.animating, self.root, self.shape, self.date, subtitle,
        NSStringFromCGAffineTransform(subtitle ? subtitle.transform : CGAffineTransformIdentity), NSStringFromCGRect(subtitle.frame));
}
- (void)captureRestGeometryIfNeeded {
    if (self.hasDateRestGeometry || self.compact || self.animating || !self.subtitle) return;
    UIView *subtitle = self.subtitle;
    if (!CGAffineTransformIsIdentity(subtitle.transform) &&
        !CGAffineTransformEqualToTransform(subtitle.transform, self.dateTransform)) return;
    self.dateRestBounds = subtitle.bounds;
    self.dateRestCenter = subtitle.center;
    if (CGAffineTransformIsIdentity(subtitle.transform)) self.dateTransform = subtitle.transform;
    self.hasDateRestGeometry = YES;
}
- (void)restoreDate {
    if (!self.subtitle) return;
    UIView *subtitle = self.subtitle;
    [UIView performWithoutAnimation:^{
        subtitle.transform = self.dateTransform;
        if (self.hasDateRestGeometry && CGAffineTransformIsIdentity(self.dateTransform)) {
            subtitle.bounds = self.dateRestBounds;
            subtitle.center = self.dateRestCenter;
        }
    }];
}
- (void)update:(BOOL)compact {
    CFTimeInterval now = CACurrentMediaTime();
    if (self.animating) {
        CGFloat root, shape, date;
        LGClockArtworkProgress(self.compact, now - self.began, &root, &shape, &date);
        CGFloat target = self.compact ? 1 : 0;
        self.root = self.fromRoot + (target - self.fromRoot) * root;
        self.shape = self.fromShape + (target - self.fromShape) * shape;
        self.date = self.fromDate + (target - self.fromDate) * date;
        self.animating = root < 1 || shape < 1 || date < 1;
    }
    if (compact != self.compact) {
        if (!self.compact) [self captureRestGeometryIfNeeded];
        self.fromRoot = self.root; self.fromShape = self.shape; self.fromDate = self.date;
        self.compact = compact;
        self.began = now;
        self.animating = YES;
        [self log:@"transition-start"];
    } else if (!compact && !self.animating) {
        [self captureRestGeometryIfNeeded];
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.root = self.shape = self.date = compact ? 1 : 0;
        self.animating = NO;
    }
}
- (void)dealloc { [self restoreDate]; }
@end
static void LGClockRestoreArtwork(UIView *timeView, NSString *reason) {
    LGClockArtworkState *state = objc_getAssociatedObject(timeView, kLGClockArtworkStateKey);
    [state log:[@"restore " stringByAppendingString:reason]];
    [state restoreDate];
    objc_setAssociatedObject(timeView, kLGClockArtworkStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LGClockObserveArtwork(void) {
    static int token;
    if (notify_register_dispatch(LGClockArtworkNotification, &token, dispatch_get_main_queue(), ^(int observer) {
        uint64_t value = 0;
        if (notify_get_state(observer, &value) != NOTIFY_STATUS_OK || gLGClockArtworkVisible == (value != 0)) return;
        gLGClockArtworkVisible = value != 0;
        LGLog(@"[ClockArtworkDate] visibility-changed visible=%d", gLGClockArtworkVisible);
        for (UIView *timeView in LGClockTimeViews().allObjects) LGClockUpdateTime(timeView);
        LGClockScheduleLayout();
    }) == NOTIFY_STATUS_OK) {
        uint64_t value = 0;
        if (notify_get_state(token, &value) == NOTIFY_STATUS_OK) gLGClockArtworkVisible = value != 0;
    }
}
