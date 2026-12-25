#import "GTGuestWindowManager.h"
#import "GTGuestRuntime.h"
#import "LiveContainer/MultitaskSupport/AppSceneViewController.h"

@interface GTGuestWindowController : UIViewController <AppSceneViewControllerDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSString *displayTitle;
@property (nonatomic, copy) NSString *bundleFolderName;
@property (nonatomic, copy) NSString *containerFolderName;
@property (nonatomic, copy) NSString *homePath;
@property (nonatomic, copy, nullable) void (^completion)(NSError * _Nullable);
@property (nonatomic, strong) AppSceneViewController *appSceneVC;
@property (nonatomic, strong) UIView *windowView;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) UIView *contentContainer;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) UIButton *maximizeButton;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIView *resizeHandle;
@property (nonatomic, assign) BOOL maximized;
@property (nonatomic, assign) CGRect restoredFrame;
@property (nonatomic, assign) BOOL completed;
@property (nonatomic, assign) BOOL closing;
- (instancetype)initWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath;
- (void)presentFromHostViewController:(UIViewController *)host;
- (void)closeWindow;
@end

@interface GTGuestWindowManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, GTGuestWindowController *> *controllers;
@end

@implementation GTGuestWindowManager

+ (instancetype)shared {
    static GTGuestWindowManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [GTGuestWindowManager new];
    });
    return manager;
}

- (instancetype)init {
    if (self = [super init]) {
        _controllers = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)hasActiveWindowForContainer:(NSString *)containerFolderName {
    return containerFolderName.length && self.controllers[containerFolderName] != nil;
}

- (void)launchGuestWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath
                        completion:(void (^)(NSError * _Nullable))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        GTGuestWindowController *existing = self.controllers[containerFolderName];
        if (existing) {
            [existing.view.superview bringSubviewToFront:existing.view];
            if (completion) completion(nil);
            return;
        }
        GTGuestWindowController *controller = [[GTGuestWindowController alloc] initWithDisplayName:displayName
                                                                                 bundleFolderName:bundleFolderName
                                                                              containerFolderName:containerFolderName
                                                                                         homePath:homePath];
        controller.completion = completion;
        self.controllers[containerFolderName] = controller;
        [controller presentFromHostViewController:[self hostViewController]];
    });
}

- (UIViewController *)hostViewController {
    UIWindow *window = [self keyWindow];
    UIViewController *root = window.rootViewController;
    if (!root) {
        UIViewController *fallback = [UIViewController new];
        window.rootViewController = fallback;
        return fallback;
    }
    // Attach to the root controller so the window stays visible after the picker sheet is dismissed.
    return root;
}

- (UIWindow *)keyWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow) return window;
        }
        if (windowScene.windows.firstObject) return windowScene.windows.firstObject;
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

- (void)removeController:(GTGuestWindowController *)controller {
    if (controller.containerFolderName.length) {
        [self.controllers removeObjectForKey:controller.containerFolderName];
    }
}

- (void)closeAllWindows {
    for (GTGuestWindowController *controller in self.controllers.allValues) {
        [controller closeWindow];
    }
}

@end

@implementation GTGuestWindowController

- (instancetype)initWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath {
    if (self = [super initWithNibName:nil bundle:nil]) {
        _displayTitle = [displayName copy];
        _bundleFolderName = [bundleFolderName copy];
        _containerFolderName = [containerFolderName copy];
        _homePath = [homePath copy];
        _maximized = NO;
        _completed = NO;
        _closing = NO;
    }
    return self;
}

- (void)buildUIInHostViewController:(UIViewController *)root {
    UIView *hostView = root.view;
    [root addChildViewController:self];
    self.view.frame = hostView.bounds;
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view.backgroundColor = UIColor.clearColor;
    [hostView addSubview:self.view];
    [self didMoveToParentViewController:root];

    CGFloat width = MIN(340.0, MAX(240.0, hostView.bounds.size.width - 32.0));
    CGFloat height = MIN(520.0, MAX(300.0, hostView.bounds.size.height - 120.0));
    CGRect initial = CGRectMake((hostView.bounds.size.width - width) / 2.0,
                                MAX(60.0, (hostView.bounds.size.height - height) / 2.0),
                                width,
                                height);
    _windowView = [[UIView alloc] initWithFrame:initial];
    _windowView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                   UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    _windowView.backgroundColor = UIColor.clearColor;
    _windowView.layer.cornerRadius = 14.0;
    _windowView.layer.masksToBounds = NO;
    _windowView.layer.shadowColor = UIColor.blackColor.CGColor;
    _windowView.layer.shadowOpacity = 0.22;
    _windowView.layer.shadowRadius = 18.0;
    _windowView.layer.shadowOffset = CGSizeMake(0, 8);
    _windowView.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
    _windowView.layer.borderColor = UIColor.separatorColor.CGColor;
    [self.view addSubview:_windowView];

    _headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, initial.size.width, 44.0)];
    _headerView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _headerView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleBottomMargin;
    _headerView.layer.cornerRadius = 14.0;
    if (@available(iOS 11.0, *)) {
        _headerView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    }
    _headerView.clipsToBounds = YES;
    [_windowView addSubview:_headerView];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, initial.size.width - 130, 44)];
    _titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _titleLabel.textColor = UIColor.labelColor;
    _titleLabel.text = _displayTitle;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [_headerView addSubview:_titleLabel];

    _closeButton = [self headerButtonWithSymbol:@"xmark.circle.fill" tint:[UIColor systemRedColor] action:@selector(closeWindow)];
    _maximizeButton = [self headerButtonWithSymbol:@"arrow.up.left.and.arrow.down.right.circle.fill" tint:[UIColor systemGreenColor] action:@selector(toggleMaximize)];
    _fullscreenButton = [self headerButtonWithSymbol:@"arrow.up.left.and.arrow.down.right" tint:[UIColor systemBlueColor] action:@selector(switchToFullscreen)];
    [self layoutHeaderButtons];

    UIPanGestureRecognizer *move = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleMove:)];
    [_headerView addGestureRecognizer:move];

    _contentContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 44.0, initial.size.width, initial.size.height - 44.0)];
    _contentContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _contentContainer.backgroundColor = UIColor.blackColor;
    _contentContainer.clipsToBounds = YES;
    _contentContainer.layer.cornerRadius = 14.0;
    if (@available(iOS 11.0, *)) {
        _contentContainer.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                                kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    }
    [_windowView addSubview:_contentContainer];

    _resizeHandle = [[UIView alloc] initWithFrame:CGRectMake(initial.size.width - 30.0, initial.size.height - 30.0, 30.0, 30.0)];
    _resizeHandle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    _resizeHandle.backgroundColor = UIColor.clearColor;
    UIImageView *grip = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.down.right"]];
    grip.tintColor = UIColor.secondaryLabelColor;
    grip.frame = CGRectMake(11, 11, 14, 14);
    [_resizeHandle addSubview:grip];
    UIPanGestureRecognizer *resize = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleResize:)];
    [_resizeHandle addGestureRecognizer:resize];
    [_windowView addSubview:_resizeHandle];
}

- (UIButton *)headerButtonWithSymbol:(NSString *)symbol tint:(UIColor *)tint action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.tintColor = tint;
    button.frame = CGRectMake(0, 8, 28, 28);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_headerView addSubview:button];
    return button;
}

- (void)layoutHeaderButtons {
    CGFloat width = _headerView.bounds.size.width;
    _closeButton.frame = CGRectMake(width - 38.0, 8, 28, 28);
    _maximizeButton.frame = CGRectMake(width - 70.0, 8, 28, 28);
    _fullscreenButton.frame = CGRectMake(width - 102.0, 8, 28, 28);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutHeaderButtons];
    _titleLabel.frame = CGRectMake(12, 0, MAX(60.0, _headerView.bounds.size.width - 112.0), 44.0);
    _resizeHandle.frame = CGRectMake(_windowView.bounds.size.width - 30.0, _windowView.bounds.size.height - 30.0, 30.0, 30.0);
    [self updateSceneFrameIfNeeded];
}

- (UIViewController *)hostViewController {
    return self.parentViewController;
}

- (void)presentFromHostViewController:(UIViewController *)host {
    [self buildUIInHostViewController:host];
    [self startGuest];
}

- (void)startGuest {
    __weak typeof(self) weakSelf = self;
    self.appSceneVC = [[AppSceneViewController alloc] initWithBundleId:_bundleFolderName
                                                              dataUUID:_containerFolderName
                                                              delegate:self];
    if (!self.appSceneVC) {
        if (!self.completed) {
            self.completed = YES;
            if (self.completion) self.completion([self genericError:@"无法启动子应用扩展"]);
        }
        [self closeWindow];
        return;
    }
    self.appSceneVC.view.frame = _contentContainer.bounds;
    self.appSceneVC.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addChildViewController:self.appSceneVC];
    [_contentContainer addSubview:self.appSceneVC.view];
    [self.appSceneVC didMoveToParentViewController:self];
    // If initialization succeeded synchronously without delegate callback, notify completion once layout happens.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!weakSelf.closing && weakSelf.appSceneVC && weakSelf.appSceneVC.pid > 0 && !weakSelf.completed) {
            weakSelf.completed = YES;
            if (weakSelf.completion) weakSelf.completion(nil);
        }
    });
}

- (NSError *)genericError:(NSString *)message {
    return [NSError errorWithDomain:@"GTGuestWindow" code:1 userInfo:@{ NSLocalizedDescriptionKey: message }];
}

- (void)updateSceneFrameIfNeeded {
    if (!self.appSceneVC || self.closing) return;
    self.appSceneVC.view.frame = _contentContainer.bounds;
    [self.appSceneVC updateFrameWithSettingsBlock:nil];
}

- (void)handleMove:(UIPanGestureRecognizer *)gesture {
    if (_maximized) return;
    UIView *superview = self.view;
    CGPoint translation = [gesture translationInView:superview];
    CGRect frame = _windowView.frame;
    frame.origin.x += translation.x;
    frame.origin.y += translation.y;
    frame.origin.x = MAX(8.0, MIN(frame.origin.x, superview.bounds.size.width - frame.size.width - 8.0));
    frame.origin.y = MAX(8.0, MIN(frame.origin.y, superview.bounds.size.height - frame.size.height - 8.0));
    _windowView.frame = frame;
    [gesture setTranslation:CGPointZero inView:superview];
}

- (void)handleResize:(UIPanGestureRecognizer *)gesture {
    if (_maximized) return;
    UIView *superview = self.view;
    CGPoint translation = [gesture translationInView:superview];
    CGRect frame = _windowView.frame;
    CGFloat minWidth = 220.0;
    CGFloat minHeight = 260.0;
    frame.size.width = MAX(minWidth, MIN(frame.size.width + translation.x, superview.bounds.size.width - frame.origin.x - 8.0));
    frame.size.height = MAX(minHeight, MIN(frame.size.height + translation.y, superview.bounds.size.height - frame.origin.y - 8.0));
    _windowView.frame = frame;
    [gesture setTranslation:CGPointZero inView:superview];
    [self.view setNeedsLayout];
}

- (void)toggleMaximize {
    if (!_maximized) {
        _restoredFrame = _windowView.frame;
        self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];
        CGRect bounds = self.view.bounds;
        UIEdgeInsets safe = self.view.safeAreaInsets;
        if (@available(iOS 11.0, *)) {
            CGRect target = UIEdgeInsetsInsetRect(bounds, safe);
            target.origin.x += 8;
            target.origin.y += 8;
            target.size.width -= 16;
            target.size.height -= 16;
            _windowView.frame = target;
        } else {
            _windowView.frame = CGRectInset(bounds, 8, 8);
        }
        _maximized = YES;
        [_maximizeButton setImage:[UIImage systemImageNamed:@"arrow.down.right.and.arrow.up.left.circle.fill"] forState:UIControlStateNormal];
    } else {
        _windowView.frame = _restoredFrame;
        self.view.backgroundColor = UIColor.clearColor;
        _maximized = NO;
        [_maximizeButton setImage:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right.circle.fill"] forState:UIControlStateNormal];
    }
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateSceneFrameIfNeeded];
    });
}

- (void)switchToFullscreen {
    NSString *bundle = [_bundleFolderName copy];
    NSString *container = [_containerFolderName copy];
    NSString *home = [_homePath copy];
    [self.closeButton setEnabled:NO];
    [self.fullscreenButton setEnabled:NO];
    [self closeWindow];
    dispatch_async(dispatch_get_main_queue(), ^{
        [GTGuestRuntime relaunchIntoGuestWithBundleName:bundle
                                    containerFolderName:container
                                              homePath:home
                                             launchURL:nil];
    });
}

- (void)closeWindow {
    if (_closing) return;
    _closing = YES;
    if (self.appSceneVC) {
        [self.appSceneVC terminate];
    }
    [self cleanupWindow];
}

- (void)cleanupWindow {
    if (self.completion && !self.completed) {
        self.completed = YES;
        // Caller expected completion; closing manually after successful start already completed.
        self.completion(nil);
    }
    if (self.appSceneVC) {
        [self.appSceneVC willMoveToParentViewController:nil];
        [self.appSceneVC.view removeFromSuperview];
        [self.appSceneVC removeFromParentViewController];
        self.appSceneVC.delegate = nil;
        self.appSceneVC = nil;
    }
    [self willMoveToParentViewController:nil];
    [self.view removeFromSuperview];
    [self removeFromParentViewController];
    [[GTGuestWindowManager shared] removeController:self];
}

#pragma mark - AppSceneViewControllerDelegate

- (void)appSceneVC:(AppSceneViewController *)vc didInitializeWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (error) {
            if (!self.completed) {
                self.completed = YES;
                if (self.completion) self.completion(error);
            }
            [self closeWindow];
            return;
        }
        if (!self.completed) {
            self.completed = YES;
            if (self.completion) self.completion(nil);
        }
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateSceneFrameIfNeeded];
        });
    });
}

- (void)appSceneVCAppDidExit:(AppSceneViewController *)vc {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.closing) {
            return;
        }
        // Guest app terminated or was killed.
        self.closing = YES;
        [self cleanupWindow];
    });
}

- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc {
    // Initial settings are applied by AppSceneViewController itself.
}

- (void)appSceneVC:(AppSceneViewController *)vc
    didUpdateFromSettings:(UIMutableApplicationSceneSettings *)settings
      transitionContext:(id)context
  lifecycleActionType:(uint32_t)actionType {
    // Let AppSceneViewController drive scene updates from its own view frame.
}

@end
