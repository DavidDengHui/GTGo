#import "GTGuestWindowManager.h"
@import AVKit;
#import "GTGuestRuntime.h"
#import "LiveContainer/MultitaskSupport/AppSceneViewController.h"

@class GTGuestWindowController;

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
@property (nonatomic, strong) UIButton *menuButton;
@property (nonatomic, strong) UIButton *pseudoButton;
@property (nonatomic, strong) UIButton *minimizeButton;
@property (nonatomic, strong) UIButton *maximizeButton;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIView *resizeHandle;
@property (nonatomic, assign) BOOL maximized;
@property (nonatomic, assign) BOOL pipMode;
@property (nonatomic, assign) BOOL pseudoExclusive;
@property (nonatomic, assign) BOOL prePseudoMaximized;
@property (nonatomic, assign) BOOL prePseudoPiP;
@property (nonatomic, assign) CGRect restoredFrame;
@property (nonatomic, assign) CGRect prePiPFrame;
@property (nonatomic, assign) CGRect prePseudoFrame;
@property (nonatomic, assign) BOOL completed;
@property (nonatomic, assign) BOOL closing;
@property (nonatomic, assign) BOOL focused;
- (instancetype)initWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath;
- (void)presentFromHostViewController:(UIViewController *)host;
- (void)closeWindow;
- (void)minimizeWindow;
- (void)minimizeWindowPiP;
- (void)unminimizeWindowPiP;
- (void)togglePiPMode;
- (void)updatePiPButton;
- (void)setFocused:(BOOL)focused;
- (void)focusSelf;
- (void)togglePseudoExclusive;
- (BOOL)isPseudoExclusiveMode;
- (void)setPseudoExclusiveMode:(BOOL)exclusive;
@end

@class GTGuestPiPManager;

@interface GTGuestWindowRootView : UIView
@property (nonatomic, weak) UIView *activeWindowView;
@property (nonatomic, copy, nullable) void (^onTouchInside)(void);
@property (nonatomic, assign) BOOL pendingFocusRequest;
@end

/// 窗口右下角的缩放手柄：只绘制贴角的半透明小弧形，不使用箭头图标。
@interface GTGuestResizeHandleView : UIView
@end

@implementation GTGuestResizeHandleView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    if (side <= 0) return;
    CGPoint center = CGPointMake(self.bounds.size.width - 14.0, self.bounds.size.height - 14.0);
    CGFloat radius = MAX(5.0, side - 14.0 - 12.0);
    UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:center
                                                       radius:radius
                                                   startAngle:0.0
                                                     endAngle:M_PI_2
                                                    clockwise:YES];
    arc.lineWidth = 1.6;
    arc.lineCapStyle = kCGLineCapRound;
    [[UIColor.labelColor colorWithAlphaComponent:0.38] setStroke];
    [arc stroke];
}
@end


@implementation GTGuestWindowRootView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.userInteractionEnabled || self.hidden || self.alpha <= 0.01) return nil;
    if (self.activeWindowView && !CGRectContainsPoint(self.activeWindowView.frame, point)) {
        return nil;
    }
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit && self.onTouchInside && !self.pendingFocusRequest) {
        self.pendingFocusRequest = YES;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) root = weakSelf;
            if (!root) return;
            root.pendingFocusRequest = NO;
            root.onTouchInside();
        });
    }
    return hit;
}
@end

/// 右侧圆形操作按钮：使用独立图层但自行跟随 tintAdjustmentMode 变暗，
/// 与左侧系统圆形按钮在弹出 Popover/菜单时保持相同的置灰层级。
@interface GTGuestCircleActionButton : UIButton
@property (nonatomic, strong) CAShapeLayer *discLayer;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIColor *discColor;
@property (nonatomic, assign) CGFloat symbolPointSize;
@property (nonatomic, copy) NSString *normalSymbolName;
@property (nonatomic, copy) NSString *activeSymbolName;
@property (nonatomic, assign) BOOL symbolActive;
@property (nonatomic, assign) BOOL forcedInactive;
- (instancetype)initWithDiscColor:(UIColor *)discColor
                     normalSymbol:(NSString *)normalSymbol
                     activeSymbol:(NSString *)activeSymbol
                    symbolPointSize:(CGFloat)pointSize
                           target:(id)target
                           action:(SEL)action;
@end

@implementation GTGuestCircleActionButton

- (instancetype)initWithDiscColor:(UIColor *)discColor
                     normalSymbol:(NSString *)normalSymbol
                     activeSymbol:(NSString *)activeSymbol
                  symbolPointSize:(CGFloat)pointSize
                           target:(id)target
                           action:(SEL)action {
    self = [super initWithFrame:CGRectMake(0, 8, 28, 28)];
    if (self) {
        self.discColor = discColor;
        self.symbolPointSize = pointSize;
        self.normalSymbolName = normalSymbol;
        self.activeSymbolName = activeSymbol ?: normalSymbol;
        self.backgroundColor = UIColor.clearColor;
        self.discLayer = [CAShapeLayer layer];
        self.discLayer.fillColor = discColor.CGColor;
        [self.layer addSublayer:self.discLayer];
        UIImageConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightSemibold];
        self.iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:self.normalSymbolName withConfiguration:config]];
        self.iconView.tintColor = UIColor.whiteColor;
        self.iconView.contentMode = UIViewContentModeCenter;
        self.iconView.userInteractionEnabled = NO;
        [self addSubview:self.iconView];
        [self addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
        [self layoutContent];
        [self updateDimming];
    }
    return self;
}

- (void)setSymbolActive:(BOOL)symbolActive {
    _symbolActive = symbolActive;
    [self updateSymbol];
    [self updateDimming];
}

- (void)updateSymbol {
    NSString *name = self.symbolActive ? self.activeSymbolName : self.normalSymbolName;
    UIImageConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:self.symbolPointSize weight:UIImageSymbolWeightSemibold];
    self.iconView.image = [UIImage systemImageNamed:name withConfiguration:config];
}

- (void)layoutContent {
    self.discLayer.frame = self.bounds;
    self.discLayer.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3.0, 3.0, 22.0, 22.0)].CGPath;
    self.iconView.frame = self.bounds;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutContent];
}

- (UIViewTintAdjustmentMode)resolvedTintAdjustmentMode {
    UIViewTintAdjustmentMode mode = self.tintAdjustmentMode;
    UIView *view = self.superview;
    while (mode == UIViewTintAdjustmentModeAutomatic && view) {
        mode = view.tintAdjustmentMode;
        view = view.superview;
    }
    if (mode == UIViewTintAdjustmentModeAutomatic && self.window) {
        mode = self.window.tintAdjustmentMode;
    }
    return mode;
}

- (void)setForcedInactive:(BOOL)forcedInactive {
    _forcedInactive = forcedInactive;
    [self updateDimming];
}

- (void)updateDimming {
    BOOL dimmed = self.forcedInactive || [self resolvedTintAdjustmentMode] == UIViewTintAdjustmentModeDimmed;
    self.discLayer.fillColor = (dimmed ? [self.discColor colorWithAlphaComponent:0.42] : self.discColor).CGColor;
    self.iconView.alpha = dimmed ? 0.62 : 1.0;
    self.discLayer.opacity = dimmed ? 0.75 : 1.0;
}

- (void)tintColorDidChange {
    [super tintColorDidChange];
    [self updateDimming];
}

- (void)setTintAdjustmentMode:(UIViewTintAdjustmentMode)tintAdjustmentMode {
    [super setTintAdjustmentMode:tintAdjustmentMode];
    [self updateDimming];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updateDimming];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.62 : 1.0;
}

@end

@interface GTGuestDockEffectView : UIVisualEffectView
@property (nonatomic, assign) BOOL collapsedBar;
@property (nonatomic, assign) NSInteger edgeSide;
@end

@implementation GTGuestDockEffectView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.userInteractionEnabled || self.hidden || self.alpha <= 0.01) return nil;
    if (self.collapsedBar && self.edgeSide != 0) {
        CGRect expanded = self.bounds;
        const CGFloat extra = 20.0;
        if (self.edgeSide == 1) {
            expanded.origin.x -= extra;
            expanded.size.width += extra;
        } else {
            expanded.size.width += extra;
        }
        expanded = CGRectInset(expanded, 0, -8.0);
        if (CGRectContainsPoint(expanded, point)) return self;
        return nil;
    }
    return [super hitTest:point withEvent:event];
}
@end

@interface GTGuestWindowManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, GTGuestWindowController *> *controllers;
@property (nonatomic, strong) NSMutableArray<NSString *> *containerOrder;
@property (nonatomic, strong) UIView *dockView;
@property (nonatomic, strong) UIStackView *dockStack;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIButton *> *dockButtons;
@property (nonatomic, assign) BOOL dockCollapsed;
@property (nonatomic, assign) BOOL dockAutoCollapseScheduled;
@property (nonatomic, assign) NSInteger dockSide;
@property (nonatomic, assign) CGFloat dockCenterY;
@property (nonatomic, assign) CGFloat dockExpandedHeight;
@property (nonatomic, assign) NSInteger dockPanMode;
@property (nonatomic, assign) NSInteger dockPanStartSide;
@property (nonatomic, assign) CGFloat dockPanStartCenterY;
@property (nonatomic, assign) CGRect dockPanStartFrame;
@property (nonatomic, weak, nullable) GTGuestWindowController *focusedController;
- (void)focusWindowController:(GTGuestWindowController *)controller;
- (void)windowControllerDidMinimize:(GTGuestWindowController *)controller;
- (GTGuestWindowController *)frontmostVisibleController;
- (void)refreshDock;
- (void)bringWindowToFrontForContainer:(NSString *)containerFolderName;
- (void)closeWindowForContainer:(NSString *)containerFolderName;
- (BOOL)anyPseudoExclusiveWindow;
- (GTGuestWindowController *)frontmostWindowController;
- (void)dockMinimizeAllTapped;
- (void)dockShowAppListTapped;
- (void)handleDockPan:(UIPanGestureRecognizer *)gesture;
- (void)handleDockTap:(UITapGestureRecognizer *)gesture;
- (void)layoutDockAnimated:(BOOL)animated;
- (void)applyDockWidth:(CGFloat)width height:(CGFloat)height x:(CGFloat)x centerY:(CGFloat)centerY;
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
        _containerOrder = [NSMutableArray array];
        _dockButtons = [NSMutableDictionary dictionary];
        _dockCollapsed = NO;
        _dockAutoCollapseScheduled = NO;
        _dockSide = 1;
        _dockCenterY = 0;
        _dockExpandedHeight = 147.0;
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
            [self bringWindowToFrontForContainer:containerFolderName];
            if (completion) completion(nil);
            return;
        }
        GTGuestWindowController *controller = [[GTGuestWindowController alloc] initWithDisplayName:displayName
                                                                                 bundleFolderName:bundleFolderName
                                                                              containerFolderName:containerFolderName
                                                                                         homePath:homePath];
        controller.completion = completion;
        self.controllers[containerFolderName] = controller;
        if (![self.containerOrder containsObject:containerFolderName]) {
            [self.containerOrder addObject:containerFolderName];
        }
        [controller presentFromHostViewController:[self hostViewController]];
        [self focusWindowController:controller];
        [self refreshDock];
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
        [self.containerOrder removeObject:controller.containerFolderName];
    }
    if (self.focusedController == controller) {
        GTGuestWindowController *next = [self frontmostVisibleController];
        self.focusedController = next;
        for (GTGuestWindowController *candidate in self.controllers.allValues) {
            [candidate setFocused:(candidate == next)];
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshDock];
    });
}

- (void)bringWindowToFrontForContainer:(NSString *)containerFolderName {
    GTGuestWindowController *controller = self.controllers[containerFolderName];
    if (!controller) return;
    controller.view.hidden = NO;
    [controller.view setNeedsLayout];
    [self focusWindowController:controller];
    [self refreshDock];
}

- (void)closeWindowForContainer:(NSString *)containerFolderName {
    GTGuestWindowController *controller = self.controllers[containerFolderName];
    [controller closeWindow];
}

- (void)closeAllWindows {
    for (GTGuestWindowController *controller in [self.controllers.allValues copy]) {
        [controller closeWindow];
    }
}

#pragma mark - Multi-app Dock

static UIImage *GTGuestDockFallbackIcon(NSString *title) {
    CGSize size = CGSizeMake(34, 34);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        [[UIColor systemBlueColor] setFill];
        [ctx fillRect:CGRectMake(0, 0, size.width, size.height)];
        NSString *letter = title.length ? [[title substringToIndex:1] uppercaseString] : @"?";
        UIFont *font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        NSDictionary<NSAttributedStringKey, id> *attrs = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: UIColor.whiteColor };
        CGSize textSize = [letter sizeWithAttributes:attrs];
        [letter drawAtPoint:CGPointMake((size.width - textSize.width) / 2.0,
                                        (size.height - textSize.height) / 2.0)
             withAttributes:attrs];
    }];
}

- (UIImage *)dockIconForController:(GTGuestWindowController *)controller {
    NSString *home = controller.homePath;
    NSString *bundleFolder = controller.bundleFolderName;
    if (home.length && bundleFolder.length) {
        NSString *jsonPath = [home stringByAppendingPathComponent:@"subapps.json"];
        NSData *data = [NSData dataWithContentsOfFile:jsonPath];
        if (data) {
            id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([root isKindOfClass:NSArray.class]) {
                for (NSDictionary *item in root) {
                    if (![item isKindOfClass:NSDictionary.class]) continue;
                    if (![item[@"bundleFolderName"] isEqualToString:bundleFolder]) continue;
                    NSString *relative = item[@"iconRelativePath"];
                    if ([relative isKindOfClass:NSString.class] && relative.length) {
                        NSString *path = [[home stringByAppendingPathComponent:@"Documents/Applications"]
                                          stringByAppendingPathComponent:bundleFolder];
                        path = [path stringByAppendingPathComponent:relative];
                        UIImage *image = [UIImage imageWithContentsOfFile:path];
                        if (image) return image;
                    }
                    break;
                }
            }
        }
    }
    return GTGuestDockFallbackIcon(controller.displayTitle);
}

- (void)applyDockWidth:(CGFloat)width height:(CGFloat)height x:(CGFloat)x centerY:(CGFloat)centerY {
    UIWindow *window = [self keyWindow];
    if (!window || !self.dockView) return;
    CGFloat topLimit = window.safeAreaInsets.top + 52.0;
    CGFloat bottomLimit = window.bounds.size.height - window.safeAreaInsets.bottom - 14.0;
    CGFloat y = centerY - height / 2.0;
    y = MAX(topLimit, MIN(y, MAX(topLimit, bottomLimit - height)));
    self.dockView.frame = CGRectMake(x, y, width, height);
    // 展开态圆角与应用图标（34pt 图标 9pt 圆角）保持一致的弧度比例，不再使用胶囊半圆。
    self.dockView.layer.cornerRadius = width > 20.0 ? MIN(width / 2.0, 11.0) : MIN(width, height) / 2.0;
    self.dockView.layer.cornerCurve = kCACornerCurveContinuous;
    self.dockView.layer.masksToBounds = YES;
    self.dockView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner |
                                          kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner;
    self.dockView.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
    self.dockView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;
    BOOL showContent = width > 20.0;
    self.dockStack.hidden = !showContent;
    self.dockStack.alpha = showContent ? MIN(1.0, MAX(0.0, (width - 18.0) / 16.0)) : 0.0;
    self.dockStack.frame = CGRectMake(4.0, 4.0, MAX(0.0, width - 8.0), MAX(0.0, height - 8.0));
    [self.dockStack layoutIfNeeded];
    GTGuestDockEffectView *dock = (GTGuestDockEffectView *)self.dockView;
    dock.collapsedBar = !showContent;
    dock.edgeSide = self.dockSide;
    BOOL pseudo = [self anyPseudoExclusiveWindow];
    self.dockView.alpha = showContent ? 0.94 : (pseudo ? 0.72 : 0.52);
    [window bringSubviewToFront:self.dockView];
}

- (void)layoutDockAnimated:(BOOL)animated {
    UIWindow *window = [self keyWindow];
    if (!window || !self.dockView) return;
    if (self.dockCenterY <= 0) {
        self.dockCenterY = CGRectGetMidY(self.dockView.frame);
        if (self.dockCenterY <= 0) self.dockCenterY = window.bounds.size.height / 2.0 + 20.0;
    }
    CGFloat width = self.dockCollapsed ? 8.0 : 42.0;
    CGFloat height = self.dockCollapsed ? 50.0 : self.dockExpandedHeight;
    CGFloat x = self.dockSide == 1 ? window.bounds.size.width - width : 0.0;
    void (^changes)(void) = ^{
        [self applyDockWidth:width height:height x:x centerY:self.dockCenterY];
    };
    if (animated) {
        [UIView animateWithDuration:0.24 delay:0.0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut animations:changes completion:nil];
    } else {
        changes();
    }
}

- (void)refreshDock {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshDock]; });
        return;
    }
    UIWindow *window = [self keyWindow];
    if (!window) return;
    NSMutableArray<GTGuestWindowController *> *ordered = [NSMutableArray array];
    for (NSString *container in self.containerOrder) {
        GTGuestWindowController *controller = self.controllers[container];
        if (controller) [ordered addObject:controller];
    }
    if (ordered.count == 0) {
        [self.dockView removeFromSuperview];
        self.dockView = nil;
        self.dockStack = nil;
        [self.dockButtons removeAllObjects];
        return;
    }
    if (!self.dockView) {
        GTGuestDockEffectView *blur = [[GTGuestDockEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
        blur.layer.masksToBounds = YES;
        blur.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
        blur.userInteractionEnabled = YES;
        blur.contentView.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull traits) {
            if (traits.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.14];
            }
            return [UIColor colorWithWhite:0.0 alpha:0.14];
        }];
        self.dockView = blur;
        self.dockStack = [[UIStackView alloc] initWithFrame:CGRectZero];
        self.dockStack.axis = UILayoutConstraintAxisVertical;
        self.dockStack.alignment = UIStackViewAlignmentCenter;
        self.dockStack.spacing = 5.0;
        [blur.contentView addSubview:self.dockStack];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockPan:)];
        pan.minimumNumberOfTouches = 1;
        pan.maximumNumberOfTouches = 1;
        pan.cancelsTouchesInView = YES;
        pan.delaysTouchesBegan = NO;
        [blur addGestureRecognizer:pan];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockTap:)];
        tap.numberOfTapsRequired = 1;
        tap.cancelsTouchesInView = NO;
        [tap requireGestureRecognizerToFail:pan];
        [blur addGestureRecognizer:tap];
    }
    if (self.dockView.superview != window) {
        [window addSubview:self.dockView];
    }
    for (UIView *view in self.dockStack.arrangedSubviews) {
        [self.dockStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [self.dockButtons removeAllObjects];

    for (GTGuestWindowController *controller in ordered) {
        NSString *container = controller.containerFolderName;
        UIImage *icon = [self dockIconForController:controller];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.frame = CGRectMake(0, 0, 34, 34);
        button.layer.cornerRadius = 9.0;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        button.layer.masksToBounds = YES;
        [button setImage:icon forState:UIControlStateNormal];
        button.imageView.contentMode = UIViewContentModeScaleAspectFill;
        button.accessibilityLabel = controller.displayTitle;
        button.accessibilityIdentifier = container;
        [button addTarget:self action:@selector(dockButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(dockButtonLongPressed:)];
        [button addGestureRecognizer:longPress];
        [NSLayoutConstraint activateConstraints:@[
            [button.widthAnchor constraintEqualToConstant:34.0],
            [button.heightAnchor constraintEqualToConstant:34.0]
        ]];
        [self.dockStack addArrangedSubview:button];
        self.dockButtons[container] = button;
    }

    UIButton *appList = [UIButton buttonWithType:UIButtonTypeSystem];
    [appList setImage:[UIImage systemImageNamed:@"square.grid.2x2.fill"] forState:UIControlStateNormal];
    appList.tintColor = UIColor.systemBlueColor;
    appList.accessibilityLabel = @"我的应用（全部最小化并回到侧载）";
    [appList addTarget:self action:@selector(dockShowAppListTapped) forControlEvents:UIControlEventTouchUpInside];
    [NSLayoutConstraint activateConstraints:@[
        [appList.widthAnchor constraintEqualToConstant:30.0],
        [appList.heightAnchor constraintEqualToConstant:30.0]
    ]];
    [self.dockStack addArrangedSubview:appList];

    self.dockExpandedHeight = MIN(window.bounds.size.height - 120.0, 38.0 + ordered.count * 39.0);
    [self layoutDockAnimated:NO];
#if DEBUG
    if (NSProcessInfo.processInfo.environment[@"GT_GUEST_WINDOW_KEEP_DOCK"] != nil) return;
#endif
    if (!self.dockAutoCollapseScheduled && !self.dockCollapsed) {
        self.dockAutoCollapseScheduled = YES;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!weakSelf) return;
            if (!weakSelf.dockCollapsed) {
                weakSelf.dockCollapsed = YES;
                [weakSelf layoutDockAnimated:YES];
            }
        });
    }
}

- (void)handleDockPan:(UIPanGestureRecognizer *)gesture {
    UIWindow *window = [self keyWindow];
    if (!window || !self.dockView) return;
    CGPoint translation = [gesture translationInView:window];
    CGPoint velocity = [gesture velocityInView:window];
    CGFloat screenWidth = window.bounds.size.width;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if (self.dockCenterY <= 0) self.dockCenterY = CGRectGetMidY(self.dockView.frame);
        self.dockPanMode = 0;
        self.dockPanStartSide = self.dockSide;
        self.dockPanStartCenterY = self.dockCenterY;
        self.dockPanStartFrame = self.dockView.frame;
        self.dockAutoCollapseScheduled = YES;
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        if (self.dockPanMode == 0) {
            if (MAX(fabs(translation.x), fabs(translation.y)) < 6.0) return;
            if (fabs(translation.x) > fabs(translation.y) * 1.2) {
                if (self.dockCollapsed) {
                    self.dockPanMode = 3;
                } else {
                    CGFloat outward = self.dockPanStartSide == 1 ? translation.x : -translation.x;
                    self.dockPanMode = outward > 0 ? 4 : 5;
                }
            } else if (fabs(translation.y) > fabs(translation.x) * 1.2) {
                self.dockPanMode = 2;
            } else {
                return;
            }
        }
        if (self.dockPanMode == 2) {
            self.dockCenterY = self.dockPanStartCenterY + translation.y;
            CGFloat width = self.dockCollapsed ? 8.0 : 42.0;
            CGFloat height = self.dockCollapsed ? 50.0 : self.dockExpandedHeight;
            CGFloat x = self.dockSide == 1 ? screenWidth - width : 0.0;
            [self applyDockWidth:width height:height x:x centerY:self.dockCenterY];
        } else if (self.dockPanMode == 3) {
            CGFloat x = CGRectGetMinX(self.dockPanStartFrame) + translation.x;
            x = MAX(0.0, MIN(screenWidth - 8.0, x));
            CGFloat y = self.dockPanStartCenterY - 25.0;
            self.dockView.frame = CGRectMake(x, y, 8.0, 50.0);
        } else if (self.dockPanMode == 4) {
            CGFloat outward = self.dockPanStartSide == 1 ? translation.x : -translation.x;
            CGFloat progress = MAX(0.0, MIN(1.0, outward / 34.0));
            CGFloat width = 42.0 - progress * 34.0;
            CGFloat height = self.dockExpandedHeight - progress * (self.dockExpandedHeight - 50.0);
            CGFloat x = self.dockSide == 1 ? screenWidth - width : 0.0;
            [self applyDockWidth:width height:height x:x centerY:self.dockCenterY];
        } else if (self.dockPanMode == 5) {
            CGFloat x = CGRectGetMinX(self.dockPanStartFrame) + translation.x;
            x = MAX(0.0, MIN(screenWidth - 42.0, x));
            CGFloat y = self.dockCenterY - self.dockExpandedHeight / 2.0;
            self.dockView.frame = CGRectMake(x, y, 42.0, self.dockExpandedHeight);
        }
        return;
    }
    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        NSInteger mode = self.dockPanMode;
        self.dockPanMode = 0;
        if (gesture.state == UIGestureRecognizerStateCancelled) {
            self.dockCenterY = CGRectGetMidY(self.dockView.frame);
            [self layoutDockAnimated:YES];
            return;
        }
        if (mode == 2) {
            self.dockCenterY = CGRectGetMidY(self.dockView.frame);
            [self layoutDockAnimated:YES];
        } else if (mode == 3) {
            CGFloat centerX = CGRectGetMidX(self.dockView.frame);
            BOOL crossed = self.dockPanStartSide == 1 ? (centerX < screenWidth / 2.0) : (centerX > screenWidth / 2.0);
            CGFloat inward = self.dockPanStartSide == 1 ? -translation.x : translation.x;
            CGFloat inwardVelocity = self.dockPanStartSide == 1 ? -velocity.x : velocity.x;
            if (crossed) {
                self.dockSide = -self.dockPanStartSide;
                self.dockCollapsed = YES;
            } else if (inward > 24.0 || inwardVelocity > 350.0) {
                self.dockCollapsed = NO;
            }
            [self layoutDockAnimated:YES];
        } else if (mode == 4) {
            CGFloat outward = self.dockPanStartSide == 1 ? translation.x : -translation.x;
            CGFloat outwardVelocity = self.dockPanStartSide == 1 ? velocity.x : -velocity.x;
            self.dockCollapsed = (outward > 18.0 || outwardVelocity > 320.0);
            [self layoutDockAnimated:YES];
        } else if (mode == 5) {
            CGFloat centerX = CGRectGetMidX(self.dockView.frame);
            BOOL crossed = self.dockSide == 1 ? (centerX < screenWidth / 2.0) : (centerX > screenWidth / 2.0);
            if (crossed) self.dockSide = -self.dockSide;
            self.dockCollapsed = NO;
            [self layoutDockAnimated:YES];
        } else {
            [self layoutDockAnimated:YES];
        }
    }
}

- (GTGuestWindowController *)frontmostVisibleController {
    for (NSString *container in self.containerOrder.reverseObjectEnumerator) {
        GTGuestWindowController *controller = self.controllers[container];
        if (controller && !controller.view.hidden) return controller;
    }
    return nil;
}

- (void)focusWindowController:(GTGuestWindowController *)controller {
    if (!controller || self.controllers[controller.containerFolderName] != controller) return;
    if (!controller.view.hidden && controller.view.superview) {
        [controller.view.superview bringSubviewToFront:controller.view];
    }
    if (self.focusedController == controller && controller.focused) return;
    self.focusedController = controller;
    for (GTGuestWindowController *candidate in self.controllers.allValues) {
        [candidate setFocused:(candidate == controller)];
    }
}

- (void)windowControllerDidMinimize:(GTGuestWindowController *)controller {
    if (self.focusedController != controller) return;
    GTGuestWindowController *next = [self frontmostVisibleController];
    self.focusedController = next;
    if (next && next.view.superview) {
        [next.view.superview bringSubviewToFront:next.view];
    }
    for (GTGuestWindowController *candidate in self.controllers.allValues) {
        [candidate setFocused:(candidate == next)];
    }
}

- (GTGuestWindowController *)frontmostWindowController {
    if (self.focusedController && !self.focusedController.view.hidden) return self.focusedController;
    GTGuestWindowController *visible = [self frontmostVisibleController];
    if (visible) return visible;
    return self.controllers[self.containerOrder.lastObject];
}

- (BOOL)anyPseudoExclusiveWindow {
    for (GTGuestWindowController *controller in self.controllers.allValues) {
        if ([controller isPseudoExclusiveMode]) return YES;
    }
    return NO;
}

- (void)dockMinimizeAllTapped {
    for (GTGuestWindowController *controller in [self.controllers.allValues copy]) {
        [controller minimizeWindow];
    }
}

- (void)minimizeAllWindows {
    [self dockMinimizeAllTapped];
}

- (void)handleDockTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    if (!self.dockCollapsed) return;
    self.dockAutoCollapseScheduled = YES;
    self.dockCollapsed = NO;
    [self layoutDockAnimated:YES];
}

- (void)dockShowAppListTapped {
    [self dockMinimizeAllTapped];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"GTGuestDockShowAppListNotification" object:nil];
}

- (void)dockButtonTapped:(UIButton *)sender {
    NSString *container = sender.accessibilityIdentifier;
    if (!container.length) return;
    [self bringWindowToFrontForContainer:container];
}

- (void)dockButtonLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIView *view = gesture.view;
    NSString *container = view.accessibilityIdentifier;
    GTGuestWindowController *controller = container.length ? self.controllers[container] : nil;
    if (!controller) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:controller.displayTitle
                                                                   message:@"切换或关闭这个子应用窗口"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"切换到该窗口" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self bringWindowToFrontForContainer:container];
    }]];
    if ([controller isPseudoExclusiveMode]) {
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"退出伪独占模式" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [controller setPseudoExclusiveMode:NO];
            [weakSelf focusWindowController:controller];
            [weakSelf refreshDock];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭窗口" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [self closeWindowForContainer:container];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIViewController *presenter = [self hostViewController];
    if (presenter) [presenter presentViewController:alert animated:YES completion:nil];
}

@end

API_AVAILABLE(ios(16.0))
@interface GTGuestPiPManager : NSObject <AVPictureInPictureControllerDelegate>
@property (class, nonatomic, readonly) GTGuestPiPManager *shared;
@property (nonatomic, readonly) BOOL isPiP;
@property (nonatomic, strong, nullable) GTGuestWindowController *displayingController;
@property (nonatomic, strong, nullable) UIView *pipVideoCallContentView;
@property (nonatomic, strong, nullable) AVPictureInPictureVideoCallViewController *pipVideoCallViewController;
@property (nonatomic, strong, nullable) AVPictureInPictureController *pipController;
@property (nonatomic, assign) BOOL observingPipBounds;
- (BOOL)isPiPWithController:(GTGuestWindowController *)controller;
- (void)startPiPWithController:(GTGuestWindowController *)controller;
- (void)stopPiP;
@end

API_AVAILABLE(ios(16.0))
@implementation GTGuestPiPManager

+ (instancetype)shared {
    static GTGuestPiPManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [self new]; });
    return instance;
}

- (instancetype)init {
    if (self = [super init]) {
        NSError *error = nil;
        AVAudioSession *session = AVAudioSession.sharedInstance;
        [session setCategory:AVAudioSessionCategoryPlayback error:&error];
        [session setActive:YES withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error];
    }
    return self;
}

- (BOOL)isPiP {
    return self.pipController.isPictureInPictureActive;
}

- (BOOL)isPiPWithController:(GTGuestWindowController *)controller {
    return self.pipController.isPictureInPictureActive && self.displayingController == controller;
}

- (void)removePipBoundsObserver {
    if (self.observingPipBounds && self.pipVideoCallViewController) {
        @try {
            [self.pipVideoCallViewController.view.layer removeObserver:self forKeyPath:@"bounds"];
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    self.observingPipBounds = NO;
}

- (void)startPiPWithController:(GTGuestWindowController *)controller {
    if (!controller.appSceneVC) return;
    BOOL wasActive = self.pipController.isPictureInPictureActive;
    [self.pipController stopPictureInPicture];
    if (self.displayingController && self.displayingController != controller) {
        [self.displayingController unminimizeWindowPiP];
    }
    self.displayingController = controller;
    NSTimeInterval delay = wasActive ? 0.35 : 0.08;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.displayingController != controller || !controller.appSceneVC) return;
        AppSceneViewController *vc = controller.appSceneVC;
        self.pipVideoCallViewController = [AVPictureInPictureVideoCallViewController new];
        self.pipVideoCallViewController.preferredContentSize = vc.view.bounds.size;
        if (vc.usesHostingControllerAPI) {
            self.pipVideoCallContentView = [[UIView alloc] initWithFrame:self.pipVideoCallViewController.view.bounds];
            self.pipVideoCallContentView.layer.anchorPoint = CGPointMake(0, 0);
            self.pipVideoCallContentView.layer.position = CGPointMake(0, 0);
            [self.pipVideoCallViewController.view addSubview:self.pipVideoCallContentView];
        } else {
            self.pipVideoCallContentView = vc.contentView;
        }
        AVPictureInPictureControllerContentSource *contentSource =
            [[AVPictureInPictureControllerContentSource alloc] initWithActiveVideoCallSourceView:vc.view
                                                                              contentViewController:self.pipVideoCallViewController];
        self.pipController = [[AVPictureInPictureController alloc] initWithContentSource:contentSource];
        self.pipController.canStartPictureInPictureAutomaticallyFromInline = YES;
        self.pipController.delegate = self;
        @try {
            [self.pipController setValue:@1 forKey:@"controlsStyle"];
        } @catch (NSException *exception) {
            (void)exception;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.displayingController != controller) return;
            [self.pipController startPictureInPicture];
        });
    });
}

- (void)stopPiP {
    if (self.pipController.isPictureInPictureActive) {
        [self.pipController stopPictureInPicture];
    } else {
        [self cleanupAfterStop];
    }
}

- (void)cleanupAfterStop {
    AppSceneViewController *vc = self.displayingController.appSceneVC;
    [self removePipBoundsObserver];
    if (vc) {
        if (vc.contentView.superview != vc.view) {
            [vc.view insertSubview:vc.contentView atIndex:0];
        }
        vc.shouldIgnoreSceneUpdates = NO;
        [vc setBackgroundNotificationEnabled:true];
        [vc.view setNeedsLayout];
        [vc.view layoutIfNeeded];
        [vc updateFrameWithSettingsBlock:nil];
    }
    self.pipVideoCallContentView.transform = CGAffineTransformIdentity;
    [self.displayingController unminimizeWindowPiP];
    [self.displayingController updatePiPButton];
}

- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    GTGuestWindowController *controller = self.displayingController;
    AppSceneViewController *vc = controller.appSceneVC;
    if (!vc) return;
    [controller minimizeWindowPiP];
    if (vc.usesHostingControllerAPI) {
        self.pipVideoCallContentView.frame = CGRectMake(0, 0, vc.view.bounds.size.width, vc.view.bounds.size.height);
        self.pipVideoCallViewController.additionalSafeAreaInsets = vc.view.safeAreaInsets;
        [self.pipVideoCallContentView addSubview:vc.contentView];
    } else {
        vc.contentView.frame = CGRectMake(0, 0, vc.view.bounds.size.width, vc.view.bounds.size.height);
    }
    [self.pipVideoCallViewController.view addSubview:self.pipVideoCallContentView];
    if (!self.observingPipBounds) {
        [self.pipVideoCallViewController.view.layer addObserver:self
                                                    forKeyPath:@"bounds"
                                                       options:NSKeyValueObservingOptionNew
                                                       context:NULL];
        self.observingPipBounds = YES;
    }
    self.pipVideoCallViewController.preferredContentSize = vc.view.bounds.size;
    [vc setBackgroundNotificationEnabled:false];
    vc.shouldIgnoreSceneUpdates = YES;
    [controller updatePiPButton];
}

- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    [self.displayingController updatePiPButton];
}

- (void)pictureInPictureControllerWillStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    AppSceneViewController *vc = self.displayingController.appSceneVC;
    vc.shouldIgnoreSceneUpdates = NO;
    [self.displayingController unminimizeWindowPiP];
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    [self cleanupAfterStop];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController
    failedToStartPictureInPictureWithError:(NSError *)error {
    NSLog(@"[GTGuestPiP] failed to start: %@", error);
    [self cleanupAfterStop];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (![keyPath isEqualToString:@"bounds"]) return;
    CGRect rect = [change[NSKeyValueChangeNewKey] CGRectValue];
    AppSceneViewController *vc = self.displayingController.appSceneVC;
    UIView *content = vc.contentView ?: self.pipVideoCallContentView;
    if (!content || rect.size.width <= 0 || rect.size.height <= 0 ||
        content.bounds.size.width <= 0 || content.bounds.size.height <= 0) return;
    CGFloat sx = rect.size.width / content.bounds.size.width;
    CGFloat sy = rect.size.height / content.bounds.size.height;
    self.pipVideoCallContentView.transform = CGAffineTransformMakeScale(sx, sy);
}

@end

@implementation GTGuestWindowController

- (void)loadView {
    GTGuestWindowRootView *rootView = [[GTGuestWindowRootView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    rootView.backgroundColor = UIColor.clearColor;
    self.view = rootView;
}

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
        _pseudoExclusive = NO;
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
    if ([self.view isKindOfClass:GTGuestWindowRootView.class]) {
        GTGuestWindowRootView *rootView = (GTGuestWindowRootView *)self.view;
        rootView.activeWindowView = _windowView;
        __weak typeof(self) weakSelf = self;
        rootView.onTouchInside = ^{
            [weakSelf focusSelf];
        };
    }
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

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(70, 0, initial.size.width - 180, 44)];
    _titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _titleLabel.textColor = UIColor.labelColor;
    _titleLabel.text = _displayTitle;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    [_headerView addSubview:_titleLabel];

    _fullscreenButton = [[GTGuestCircleActionButton alloc] initWithDiscColor:UIColor.systemBlueColor
                                                              normalSymbol:@"viewfinder"
                                                              activeSymbol:nil
                                                           symbolPointSize:9.0
                                                                    target:self
                                                                    action:@selector(switchToFullscreen)];
    [_headerView addSubview:_fullscreenButton];
    _menuButton = [[GTGuestCircleActionButton alloc] initWithDiscColor:UIColor.systemGrayColor
                                                          normalSymbol:@"pip.enter"
                                                          activeSymbol:@"pip.exit"
                                                       symbolPointSize:10.0
                                                                target:self
                                                                action:@selector(togglePiPMode)];
    [_headerView addSubview:_menuButton];
    _pseudoButton = [[GTGuestCircleActionButton alloc] initWithDiscColor:UIColor.systemIndigoColor
                                                            normalSymbol:@"rectangle.inset.filled"
                                                            activeSymbol:@"arrow.down.right.and.arrow.up.left"
                                                         symbolPointSize:10.0
                                                                  target:self
                                                                  action:@selector(togglePseudoExclusive)];
    [_headerView addSubview:_pseudoButton];
    _closeButton = [self headerButtonWithSymbol:@"xmark.circle.fill" tint:[UIColor systemRedColor] action:@selector(closeWindow)];
    _maximizeButton = [self headerButtonWithSymbol:@"arrow.up.left.and.arrow.down.right.circle.fill" tint:[UIColor systemGreenColor] action:@selector(toggleMaximize)];
    _minimizeButton = [self headerButtonWithSymbol:@"minus.circle.fill" tint:[UIColor systemYellowColor] action:@selector(minimizeWindow)];
    _fullscreenButton.accessibilityLabel = @"独占模式";
    _menuButton.accessibilityLabel = @"启用画中画";
    _pseudoButton.accessibilityLabel = @"进入伪独占模式";
    _minimizeButton.accessibilityLabel = @"最小化";
    _maximizeButton.accessibilityLabel = @"最大化";
    _closeButton.accessibilityLabel = @"关闭窗口";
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

    _resizeHandle = [[GTGuestResizeHandleView alloc] initWithFrame:CGRectMake(initial.size.width - 34.0, initial.size.height - 34.0, 34.0, 34.0)];
    _resizeHandle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    UIPanGestureRecognizer *resize = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleResize:)];
    [_resizeHandle addGestureRecognizer:resize];
    [_windowView addSubview:_resizeHandle];
    NSString *savedState = [self savedWindowState];
    if ([savedState isEqualToString:@"maximized"]) {
        [self applyMaximizedState:YES];
    } else if ([savedState isEqualToString:@"pseudo"]) {
        [self setPseudoExclusiveMode:YES];
    }
}

- (NSString *)windowStateKey {
    NSString *identity = _containerFolderName.length ? _containerFolderName : _bundleFolderName;
    return [NSString stringWithFormat:@"GTGuestWindowState.%@", identity ?: @"default"];
}

- (NSString *)savedWindowState {
    NSString *state = [NSUserDefaults.standardUserDefaults stringForKey:[self windowStateKey]];
    if ([state isEqualToString:@"maximized"] || [state isEqualToString:@"pseudo"]) return state;
    return @"small";
}

- (void)persistWindowState:(NSString *)state {
    NSString *valid = ([state isEqualToString:@"maximized"] || [state isEqualToString:@"pseudo"]) ? state : @"small";
    [NSUserDefaults.standardUserDefaults setObject:valid forKey:[self windowStateKey]];
    [NSUserDefaults.standardUserDefaults synchronize];
}

- (void)persistCurrentWindowState {
    if (_pseudoExclusive) {
        [self persistWindowState:@"pseudo"];
    } else if (_maximized) {
        [self persistWindowState:@"maximized"];
    } else {
        [self persistWindowState:@"small"];
    }
}

- (void)applyMaximizedState:(BOOL)maximized {
    if (maximized) {
        if (!_maximized) _restoredFrame = _windowView.frame;
        self.view.backgroundColor = UIColor.clearColor;
        _windowView.frame = self.view.bounds;
        _windowView.layer.cornerRadius = 0;
        _windowView.layer.shadowOpacity = 0;
        _windowView.layer.borderWidth = 0;
        _headerView.layer.cornerRadius = 0;
        _contentContainer.layer.cornerRadius = 0;
        _headerView.backgroundColor = UIColor.systemBackgroundColor;
        _resizeHandle.hidden = YES;
        _maximized = YES;
        [_maximizeButton setImage:[UIImage systemImageNamed:@"arrow.down.right.and.arrow.up.left.circle.fill"] forState:UIControlStateNormal];
    } else {
        if (_restoredFrame.size.width > 0 && _restoredFrame.size.height > 0) {
            _windowView.frame = _restoredFrame;
        }
        self.view.backgroundColor = UIColor.clearColor;
        _windowView.layer.cornerRadius = 14.0;
        _windowView.layer.shadowOpacity = 0.22;
        _windowView.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
        _headerView.layer.cornerRadius = 14.0;
        _headerView.backgroundColor = UIColor.secondarySystemBackgroundColor;
        _contentContainer.layer.cornerRadius = 14.0;
        _resizeHandle.hidden = NO;
        _maximized = NO;
        [_maximizeButton setImage:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right.circle.fill"] forState:UIControlStateNormal];
    }
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateSceneFrameIfNeeded];
    });
}

- (UIButton *)headerButtonWithSymbol:(NSString *)symbol tint:(UIColor *)tint action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    if (symbol.length) {
        [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    }
    button.tintColor = tint;
    button.frame = CGRectMake(0, 8, 28, 28);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_headerView addSubview:button];
    return button;
}

- (void)layoutHeaderButtons {
    CGFloat width = _headerView.bounds.size.width;
    CGFloat topInset = (_maximized && !_pseudoExclusive) ? MAX(0.0, self.view.safeAreaInsets.top) : 0.0;
    CGFloat buttonY = topInset + 8.0;
    // 仿 macOS 窗口：左侧红/黄/绿三个操作按钮，右侧独占、画中画与伪独占三个圆形按钮。
    _closeButton.frame = CGRectMake(10.0, buttonY, 28, 28);
    _minimizeButton.frame = CGRectMake(40.0, buttonY, 28, 28);
    _maximizeButton.frame = CGRectMake(70.0, buttonY, 28, 28);
    _fullscreenButton.frame = CGRectMake(width - 102.0, buttonY, 28, 28);
    _pseudoButton.frame = CGRectMake(width - 70.0, buttonY, 28, 28);
    _menuButton.frame = CGRectMake(width - 38.0, buttonY, 28, 28);
}

- (void)layoutContentFrames {
    CGFloat width = _windowView.bounds.size.width;
    CGFloat height = _windowView.bounds.size.height;
    CGFloat topInset = 0.0;
    if (_pseudoExclusive) {
        _headerView.hidden = YES;
        _headerView.frame = CGRectMake(0, 0, width, 0);
        _contentContainer.frame = CGRectMake(0, 0, width, height);
    } else {
        topInset = _maximized ? MAX(0.0, self.view.safeAreaInsets.top) : 0.0;
        CGFloat headerHeight = 44.0 + topInset;
        _headerView.frame = CGRectMake(0, 0, width, headerHeight);
        _contentContainer.frame = CGRectMake(0, headerHeight, width, MAX(0, height - headerHeight));
    }
    CGFloat headerWidth = _headerView.bounds.size.width;
    CGFloat titleWidth = MAX(48.0, headerWidth - 220.0);
    _titleLabel.frame = CGRectMake((headerWidth - titleWidth) / 2.0, topInset, titleWidth, 44.0);
    _resizeHandle.frame = CGRectMake(width - 34.0, height - 34.0, 34.0, 34.0);
    [_resizeHandle setNeedsDisplay];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutHeaderButtons];
    [self layoutContentFrames];
    [self updateSceneFrameIfNeeded];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self layoutHeaderButtons];
    [self layoutContentFrames];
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
    if (_maximized || _pipMode) return;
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
    [self focusSelf];
    if (_pipMode) return;
    BOOL next = !_maximized;
    [self applyMaximizedState:next];
    [self persistWindowState:next ? @"maximized" : @"small"];
}

- (void)updatePiPButton {
    BOOL active = _pipMode;
    if (@available(iOS 16.0, *)) {
        active = active || [GTGuestPiPManager.shared isPiPWithController:self];
    }
    if ([self.menuButton isKindOfClass:GTGuestCircleActionButton.class]) {
        ((GTGuestCircleActionButton *)self.menuButton).symbolActive = active;
    }
    self.menuButton.accessibilityLabel = active ? @"退出画中画" : @"启用画中画";
    [self refreshDimmingForActionButtons];
}

- (void)focusSelf {
    [[GTGuestWindowManager shared] focusWindowController:self];
}

- (void)setFocused:(BOOL)focused {
    if (_focused == focused) return;
    _focused = focused;
    UIColor *closeTint = focused ? UIColor.systemRedColor : UIColor.systemGray3Color;
    UIColor *minTint = focused ? UIColor.systemYellowColor : UIColor.systemGray3Color;
    UIColor *maxTint = focused ? UIColor.systemGreenColor : UIColor.systemGray3Color;
    self.closeButton.tintColor = closeTint;
    self.minimizeButton.tintColor = minTint;
    self.maximizeButton.tintColor = maxTint;
    for (UIButton *button in @[self.fullscreenButton, self.menuButton, self.pseudoButton]) {
        if ([button isKindOfClass:GTGuestCircleActionButton.class]) {
            ((GTGuestCircleActionButton *)button).forcedInactive = !focused;
        }
    }
    [self refreshDimmingForActionButtons];
}

- (int)guestPID {
    return self.appSceneVC.pid;
}

- (BOOL)isPiPModeActive {
    if (@available(iOS 16.0, *)) {
        return [GTGuestPiPManager.shared isPiPWithController:self] || _pipMode;
    }
    return NO;
}

- (void)togglePiPMode {
    [self focusSelf];
    if (@available(iOS 16.0, *)) {
        if ([GTGuestPiPManager.shared isPiPWithController:self]) {
            [GTGuestPiPManager.shared stopPiP];
        } else {
            [GTGuestPiPManager.shared startPiPWithController:self];
        }
    }
}

- (void)minimizeWindowPiP {
    if (_pipMode) return;
    _pipMode = YES;
    [self updatePiPButton];
    self.view.hidden = NO;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.windowView.alpha = 0.0;
    } completion:^(BOOL finished) {
        if (self.pipMode) {
            self.view.hidden = YES;
        }
        self.windowView.alpha = 1.0;
    }];
}

- (void)unminimizeWindowPiP {
    if (!_pipMode) {
        self.view.hidden = NO;
        self.windowView.alpha = 1.0;
        [self updatePiPButton];
        return;
    }
    _pipMode = NO;
    self.view.hidden = NO;
    self.windowView.alpha = 0.0;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.windowView.alpha = 1.0;
    } completion:nil];
    [self updatePiPButton];
}

- (void)togglePseudoExclusive {
    [self focusSelf];
    [self setPseudoExclusiveMode:!_pseudoExclusive];
}

- (void)updatePseudoButton {
    if ([self.pseudoButton isKindOfClass:GTGuestCircleActionButton.class]) {
        ((GTGuestCircleActionButton *)self.pseudoButton).symbolActive = _pseudoExclusive;
    }
    self.pseudoButton.accessibilityLabel = _pseudoExclusive ? @"退出伪独占模式" : @"进入伪独占模式";
    [self refreshDimmingForActionButtons];
}

- (void)refreshDimmingForActionButtons {
    for (UIButton *button in @[self.fullscreenButton, self.menuButton, self.pseudoButton]) {
        if ([button isKindOfClass:GTGuestCircleActionButton.class]) {
            [((GTGuestCircleActionButton *)button) updateDimming];
        }
    }
}

- (void)minimizeWindow {
    [self focusSelf];
    if (_pipMode) return;
    self.view.hidden = YES;
    [[GTGuestWindowManager shared] windowControllerDidMinimize:self];
}

- (BOOL)isPseudoExclusiveMode {
    return self.pseudoExclusive;
}

- (void)setPseudoExclusiveMode:(BOOL)exclusive {
    if (exclusive == _pseudoExclusive) return;
    if (exclusive && _pipMode) return;
    if (exclusive) {
        [self focusSelf];
        _prePseudoFrame = _windowView.frame;
        _prePseudoMaximized = _maximized;
        _pseudoExclusive = YES;
        _headerView.hidden = YES;
        _resizeHandle.hidden = YES;
        self.view.hidden = NO;
        self.view.backgroundColor = UIColor.clearColor;
        _windowView.frame = self.view.bounds;
        _windowView.layer.cornerRadius = 0;
        _windowView.layer.shadowOpacity = 0;
        _windowView.layer.borderWidth = 0;
        _headerView.layer.cornerRadius = 0;
        _contentContainer.layer.cornerRadius = 0;
    } else {
        _pseudoExclusive = NO;
        _headerView.hidden = NO;
        _windowView.frame = CGRectIsEmpty(_prePseudoFrame) ? _restoredFrame : _prePseudoFrame;
        _windowView.layer.cornerRadius = _prePseudoMaximized ? 0 : 14.0;
        _windowView.layer.shadowOpacity = _prePseudoMaximized ? 0 : 0.22;
        _windowView.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
        _headerView.layer.cornerRadius = _prePseudoMaximized ? 0 : 14.0;
        _contentContainer.layer.cornerRadius = _prePseudoMaximized ? 0 : 14.0;
        _maximized = _prePseudoMaximized;
        _resizeHandle.hidden = _maximized;
        _maximizeButton.enabled = YES;
        _maximizeButton.alpha = 1.0;
        _minimizeButton.enabled = YES;
        _minimizeButton.alpha = 1.0;
        [self updatePiPButton];
    }
    [self persistWindowState:_pseudoExclusive ? @"pseudo" : (_prePseudoMaximized ? @"maximized" : @"small")];
    [self updatePseudoButton];
    [self updatePiPButton];
    [self layoutHeaderButtons];
    [self layoutContentFrames];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateSceneFrameIfNeeded];
    });
}

- (void)switchToFullscreen {
    [self focusSelf];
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
    [self focusSelf];
    if (_closing) return;
    _closing = YES;
    if (self.appSceneVC) {
        [self.appSceneVC terminate];
    }
    [self cleanupWindow];
}

- (void)cleanupWindow {
    [self persistCurrentWindowState];
    if (self.completion && !self.completed) {
        self.completed = YES;
        // Caller expected completion; closing manually after successful start already completed.
        self.completion(nil);
    }
    if (@available(iOS 16.0, *)) {
        if ([GTGuestPiPManager.shared isPiPWithController:self]) {
            [GTGuestPiPManager.shared stopPiP];
        }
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
#if DEBUG
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSDictionary<NSString *, NSString *> *env = NSProcessInfo.processInfo.environment;
            NSString *scale = env[@"GT_GUEST_WINDOW_SCALE"];
            if (scale.doubleValue > 0) {
                self.appSceneVC.scaleRatio = MAX(0.6, MIN(1.4, scale.doubleValue));
                [self.view setNeedsLayout];
                [self.view layoutIfNeeded];
                [self updateSceneFrameIfNeeded];
            }
            if (env[@"GT_GUEST_WINDOW_MAXIMIZE"]) [self toggleMaximize];
            if (env[@"GT_GUEST_WINDOW_PIP"]) [self togglePiPMode];
            if (env[@"GT_GUEST_WINDOW_PSEUDO"]) [self setPseudoExclusiveMode:YES];
        });
#endif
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
