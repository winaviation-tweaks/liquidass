#import "LGAppListController.h"
#import "LGPrefsDataSupport.h"
#import "LGPrefsUIHelpers.h"
#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGFramework.h"
#import <objc/message.h>
#import <dlfcn.h>

static NSArray<NSString *> *LGAppListIdentifiers(id value, NSArray<NSString *> *defaults) {
    NSArray *entries = [value isKindOfClass:NSArray.class] ? value :
        [value isKindOfClass:NSString.class] ? [value componentsSeparatedByCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@"\n,;"]] : defaults;
    NSDictionary *aliases = @{@"newterm": @"ws.hbang.Terminal", @"filza": @"com.tigisoftware.Filza",
        @"tiktok": @"com.zhiliaoapp.musically", @"discord": @"com.hammerandchisel.discord"};
    NSMutableOrderedSet *result = [NSMutableOrderedSet orderedSet];
    for (id entry in entries) {
        if (![entry isKindOfClass:NSString.class]) continue;
        NSString *identifier = [entry stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (identifier.length && ![identifier hasPrefix:@"#"])
            [result addObject:aliases[identifier.lowercaseString] ?: identifier];
    }
    return result.array;
}

static BOOL LGAppListMatchesQuery(NSDictionary *app, NSString *query) {
    return !query.length || [app[@"name"] localizedStandardContainsString:query] ||
        [app[@"id"] localizedStandardContainsString:query];
}

static CACornerMask LGAppListRowCorners(NSUInteger row, NSUInteger count) {
    CACornerMask corners = 0;
    if (row == 0) corners |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    if (count && row == count - 1) corners |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    return corners;
}

static NSArray<NSString *> *LGAppListCanonicalIdentifiers(NSArray<NSString *> *identifiers, NSArray<NSDictionary *> *apps) {
    NSMutableDictionary *canonical = [NSMutableDictionary dictionary];
    for (NSDictionary *app in apps) canonical[[app[@"id"] lowercaseString]] = app[@"id"];
    NSMutableOrderedSet *result = [NSMutableOrderedSet orderedSet];
    for (NSString *identifier in identifiers)
        [result addObject:canonical[identifier.lowercaseString] ?: identifier];
    return result.array;
}

static id LGAppListValue(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [object respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

static NSArray<NSDictionary *> *LGAppListApplications(void) {
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspaceClass) {
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
        workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    }
    id workspace = LGAppListValue(workspaceClass, @"defaultWorkspace");
    SEL enumerate = NSSelectorFromString(@"enumerateApplicationsOfType:block:");
    NSMutableArray *proxies = [NSMutableArray array];
    if ([workspace respondsToSelector:enumerate]) {
        void (^collect)(id) = ^(id proxy) { if (proxy) [proxies addObject:proxy]; };
        ((void (*)(id, SEL, NSUInteger, id))objc_msgSend)(workspace, enumerate, 0, collect);
        ((void (*)(id, SEL, NSUInteger, id))objc_msgSend)(workspace, enumerate, 1, collect);
    } else {
        id installed = LGAppListValue(workspace, @"allInstalledApplications");
        if ([installed isKindOfClass:NSArray.class]) [proxies addObjectsFromArray:installed];
    }
    if (!workspace || !proxies.count) return nil;
    NSMutableDictionary *apps = [NSMutableDictionary dictionary];
    for (id proxy in proxies) {
        @try {
            NSString *identifier = LGAppListValue(proxy, @"bundleIdentifier");
            if (![identifier isKindOfClass:NSString.class] || !identifier.length ||
                [identifier hasPrefix:@"com.apple.webapp"]) continue;
            id record = LGAppListValue(proxy, @"correspondingApplicationRecord");
            id tags = LGAppListValue(proxy, @"appTags");
            id recordTags = LGAppListValue(record, @"appTags");
            if (([tags isKindOfClass:NSArray.class] && [tags containsObject:@"hidden"]) ||
                ([recordTags isKindOfClass:NSArray.class] && [recordTags containsObject:@"hidden"])) continue;
            SEL prohibited = NSSelectorFromString(@"isLaunchProhibited");
            if ([proxy respondsToSelector:prohibited] &&
                ((BOOL (*)(id, SEL))objc_msgSend)(proxy, prohibited)) continue;
            NSString *name = LGAppListValue(proxy, @"localizedName");
            apps[identifier] = @{@"id": identifier,
                @"name": [name isKindOfClass:NSString.class] && name.length ? name : identifier};
        } @catch (__unused NSException *exception) {}
    }
    return apps.allValues;
}

@interface LGAppListController () <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@property(nonatomic, copy) NSString *preferenceKey;
@property(nonatomic, strong) NSMutableOrderedSet<NSString *> *selectedIdentifiers;
@property(nonatomic, copy) NSArray<NSDictionary *> *applications;
@property(nonatomic, copy) NSArray<NSDictionary *> *filteredApplications;
@property(nonatomic, strong) UITableView *tableView;
@property(nonatomic, strong) UISearchBar *appSearch;
@property(nonatomic, strong) LGSearchPillView *searchContainer;
@property(nonatomic, strong) NSLayoutConstraint *searchBottom;
@property(nonatomic, strong) UIView *bottomFade;
@property(nonatomic, strong) NSCache<NSString *, UIImage *> *icons;
@end

@implementation LGAppListController
- (instancetype)initWithPreferenceKey:(NSString *)key title:(NSString *)title
                             defaults:(NSArray<NSString *> *)defaults {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    self.preferenceKey = key;
    self.title = title;
    self.selectedIdentifiers = [NSMutableOrderedSet orderedSetWithArray:
        LGAppListIdentifiers(LGReadPreferenceObject(key, defaults), defaults)];
    self.icons = [NSCache new];
    self.icons.countLimit = 80;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LGApplyNavigationBarAppearance(self.navigationItem);
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.tableView];
    self.tableView.rowHeight = 60;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    Class fadeClass = NSClassFromString(@"LGNavigationTopFadeView");
    if (fadeClass && [fadeClass isSubclassOfClass:UIView.class]) {
        self.bottomFade = [[fadeClass alloc] initWithFrame:CGRectZero];
        self.bottomFade.transform = CGAffineTransformMakeScale(1, -1);
        self.bottomFade.userInteractionEnabled = NO;
        [self.view addSubview:self.bottomFade];
    }
    self.appSearch = [[UISearchBar alloc] initWithFrame:CGRectZero];
    self.appSearch.delegate = self;
    self.appSearch.placeholder = LGLocalized(@"prefs.app_list.search");
    self.appSearch.returnKeyType = UIReturnKeyDone;
    self.appSearch.enablesReturnKeyAutomatically = NO;
    self.searchContainer = [[LGSearchPillView alloc] initWithSearchBar:self.appSearch];
    self.searchContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.searchContainer];
    if (@available(iOS 15, *)) {
        self.searchBottom = [self.searchContainer.bottomAnchor
            constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-12];
    } else {
        self.searchBottom = [self.searchContainer.bottomAnchor
            constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
            name:UIKeyboardWillChangeFrameNotification object:nil];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.searchContainer.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [self.searchContainer.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [self.searchContainer.heightAnchor constraintEqualToConstant:48],
        self.searchBottom,
    ]];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.definesPresentationContext = YES;
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    [spinner startAnimating];
    self.tableView.backgroundView = spinner;
    __weak LGAppListController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *applications = nil;
        @try { applications = LGAppListApplications(); }
        @catch (__unused NSException *exception) {}
        dispatch_async(dispatch_get_main_queue(), ^{
            LGAppListController *controller = weakSelf;
            if (!controller) return;
            NSMutableDictionary *catalog = [NSMutableDictionary dictionary];
            for (NSDictionary *app in applications) catalog[app[@"id"]] = app;
            controller.selectedIdentifiers = [NSMutableOrderedSet orderedSetWithArray:
                LGAppListCanonicalIdentifiers(controller.selectedIdentifiers.array, applications)];
            for (NSString *identifier in controller.selectedIdentifiers)
                if (!catalog[identifier]) catalog[identifier] = @{@"id": identifier, @"name": identifier};
            controller.applications = [catalog.allValues sortedArrayUsingComparator:
                ^NSComparisonResult(NSDictionary *first, NSDictionary *second) {
                    return [first[@"name"] localizedStandardCompare:second[@"name"]];
                }];
            controller.tableView.backgroundView = nil;
            [controller filterApplications];
            if (!applications) {
                UILabel *message = [UILabel new];
                message.text = LGLocalized(@"prefs.app_list.unavailable");
                message.textColor = UIColor.secondaryLabelColor;
                message.textAlignment = NSTextAlignmentCenter;
                message.numberOfLines = 0;
                controller.tableView.tableFooterView = message;
                message.frame = CGRectMake(0, 0, controller.tableView.bounds.size.width, 80);
            }
        });
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    LGApplyNavigationBarAppearance(self.navigationItem);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.navigationController.viewControllers.count > 1) {
        self.navigationController.interactivePopGestureRecognizer.delegate = nil;
        self.navigationController.interactivePopGestureRecognizer.enabled = YES;
    }
}

- (void)filterApplications {
    NSString *query = [self.appSearch.text
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.filteredApplications = [self.applications filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSDictionary *app, NSDictionary *bindings) {
            return LGAppListMatchesQuery(app, query);
        }]];
    [self.tableView reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect fade = LGSearchPillBottomFadeFrame(self.view.bounds, self.searchContainer.frame);
    self.bottomFade.bounds = CGRectMake(0, 0, fade.size.width, fade.size.height);
    self.bottomFade.center = CGPointMake(CGRectGetMidX(fade), CGRectGetMidY(fade));
    [self.searchContainer setNeedsLayout];
    UIEdgeInsets inset = self.tableView.contentInset;
    inset.bottom = LGSearchPillContentInset(self.view.bounds, self.searchContainer.frame, self.view.safeAreaInsets.bottom);
    if (!UIEdgeInsetsEqualToEdgeInsets(inset, self.tableView.contentInset)) self.tableView.contentInset = inset;
    self.tableView.scrollIndicatorInsets = inset;
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self filterApplications];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)keyboardChanged:(NSNotification *)notification {
    CGRect screen = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect window = [self.view.window convertRect:screen fromWindow:nil];
    CGRect frame = [self.view convertRect:window fromView:self.view.window];
    CGRect overlap = CGRectIntersection(self.view.bounds, frame);
    CGFloat height = !CGRectIsNull(overlap) && CGRectGetMaxY(overlap) >= CGRectGetMaxY(self.view.bounds)
        ? overlap.size.height : 0;
    self.searchBottom.constant = -12 - MAX(0, height - self.view.safeAreaInsets.bottom);
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationOptions options = [notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16;
    [UIView animateWithDuration:duration delay:0 options:options | UIViewAnimationOptionBeginFromCurrentState
        animations:^{ [self.view layoutIfNeeded]; } completion:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredApplications.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return 8.0;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return 0.01;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"app"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"app"];
        UIView *background = [UIView new];
        background.layer.cornerRadius = 23.25;
        background.layer.cornerCurve = kCACornerCurveContinuous;
        background.layer.masksToBounds = YES;
        cell.backgroundView = background;
        UIView *selected = [UIView new];
        selected.layer.cornerRadius = 23.25;
        selected.layer.cornerCurve = kCACornerCurveContinuous;
        selected.layer.masksToBounds = YES;
        selected.backgroundColor = UIColor.tertiarySystemFillColor;
        cell.selectedBackgroundView = selected;
    }
    cell.backgroundColor = UIColor.clearColor;
    cell.backgroundView.backgroundColor = LGSubpageCardBackgroundColor();
    CACornerMask corners = LGAppListRowCorners(indexPath.row, self.filteredApplications.count);
    for (UIView *background in @[cell.backgroundView, cell.selectedBackgroundView]) {
        background.layer.cornerRadius = corners ? 23.25 : 0;
        background.layer.maskedCorners = corners;
    }
    NSDictionary *app = self.filteredApplications[indexPath.row];
    NSString *identifier = app[@"id"];
    cell.textLabel.text = app[@"name"];
    cell.detailTextLabel.text = identifier;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    UIImage *icon = [self.icons objectForKey:identifier];
    if (!icon) {
        SEL selector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
        Class imageClass = UIImage.class;
        @try {
            if ([imageClass respondsToSelector:selector])
                icon = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(
                    imageClass, selector, identifier, 0, UIScreen.mainScreen.scale);
        } @catch (__unused NSException *exception) {}
        icon = icon ?: [UIImage systemImageNamed:@"app.fill"];
        if (icon) {
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(36, 36)];
            UIImage *source = icon;
            icon = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
                [source drawInRect:CGRectMake(0, 0, 36, 36)];
            }];
            [self.icons setObject:icon forKey:identifier];
        }
    }
    cell.imageView.image = icon;
    UISwitch *toggle = [[LGPrefsSwitchClass() alloc] initWithFrame:CGRectZero];
    toggle.accessibilityLabel = app[@"name"];
    toggle.accessibilityIdentifier = identifier;
    toggle.on = [self.selectedIdentifiers containsObject:identifier];
    [toggle addTarget:self action:@selector(appToggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)appToggled:(UISwitch *)toggle {
    NSString *identifier = toggle.accessibilityIdentifier;
    if (!identifier.length) return;
    if (toggle.on) [self.selectedIdentifiers addObject:identifier];
    else [self.selectedIdentifiers removeObject:identifier];
    LGWritePreferenceObject(self.preferenceKey, self.selectedIdentifiers.array);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UISwitch *toggle = (UISwitch *)[tableView cellForRowAtIndexPath:indexPath].accessoryView;
    [toggle setOn:!toggle.on animated:YES];
    [self appToggled:toggle];
}
@end
