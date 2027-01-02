#import "GTGuestWindowManager.h"
@import AVKit;
#import "GTBackgroundKeepAlive.h"
#import "GTGuestRuntime.h"
#import "LiveContainer/MultitaskSupport/AppSceneViewController.h"

typedef NS_ENUM(NSInteger, GTGuestTileLayout) {
    GTGuestTileLayoutNone = 0,
    GTGuestTileLayoutLeft,
    GTGuestTileLayoutRight,
    GTGuestTileLayoutTop,
    GTGuestTileLayoutBottom,
    GTGuestTileLayoutTopLeft,
    GTGuestTileLayoutTopRight,
    GTGuestTileLayoutBottomLeft,
    GTGuestTileLayoutBottomRight
};

static const CGFloat GTGuestHeaderCompactWidth = 320.0;
static const CGFloat GTGuestHeaderHeight = 36.0;
static const CGFloat GTGuestHeaderButtonSize = 28.0;

static UIAlertAction *GTGuestAction(NSString *title, NSString *symbol, UIAlertActionStyle style,
                                    void (^handler)(UIAlertAction * _Nonnull)) {
    UIAlertAction *action = [UIAlertAction actionWithTitle:title style:style handler:handler];
    if (symbol.length) {
        UIImageConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:17.0
                                                                                     weight:UIImageSymbolWeightMedium];
        UIImage *image = [UIImage systemImageNamed:symbol withConfiguration:config];
        if (image) {
            image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            @try { [action setValue:image forKey:@"image"]; } @catch (NSException *exception) { (void)exception; }
        }
    }
    return action;
}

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
@property (nonatomic, strong) UIView *titlePillView;
@property (nonatomic, strong) UIImageView *titleChevronView;
@property (nonatomic, assign) BOOL titleChevronRotated;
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
@property (nonatomic, assign) BOOL titleBarHidden;
@property (nonatomic, assign) GTGuestTileLayout tiledLayout;
@property (nonatomic, assign) CGFloat scaleRatio;
@property (nonatomic, assign) BOOL prePseudoMaximized;
@property (nonatomic, assign) BOOL prePseudoPiP;
@property (nonatomic, assign) CGRect restoredFrame;
@property (nonatomic, assign) CGRect prePiPFrame;
@property (nonatomic, assign) CGRect prePseudoFrame;
@property (nonatomic, assign) BOOL completed;
@property (nonatomic, assign) BOOL closing;
@property (nonatomic, assign) BOOL focused;
@property (nonatomic, assign) BOOL dockAnimating;
@property (nonatomic, assign) BOOL startedSuccessfully;
@property (nonatomic, assign) BOOL minimizedInDock;
/// Set when the guest process ends unexpectedly in the background: the window
/// is gone from this process but its saved record stays for restoration when
/// the host returns to the foreground.
@property (nonatomic, assign) BOOL preserveActiveRecord;
- (instancetype)initWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath;
- (void)presentFromHostViewController:(UIViewController *)host;
- (void)closeWindow;
- (void)closeWindowImmediately;
- (void)minimizeWindow;
- (void)minimizeToDockAnimatedWithCompletion:(void (^ _Nullable)(void))completion;
- (void)animateGrowFromDockWithCompletion:(void (^ _Nullable)(void))completion;
- (void)minimizeWindowPiP;
- (void)unminimizeWindowPiP;
- (void)togglePiPMode;
- (void)updatePiPButton;
- (void)setFocused:(BOOL)focused;
- (void)focusSelf;
- (void)togglePseudoExclusive;
- (BOOL)isPseudoExclusiveMode;
- (void)setPseudoExclusiveMode:(BOOL)exclusive;
- (void)refreshWindowCornerStyle;
- (void)switchToFullscreen;
- (void)performSwitchToFullscreen;
- (void)setTitleMenuExpanded:(BOOL)expanded animated:(BOOL)animated;
- (void)toggleMaximize;
- (void)minimizeWindow;
- (void)closeWindow;
- (BOOL)isPiPModeActive;
- (CGFloat)guestScaleRatio;
- (void)setGuestScaleRatio:(CGFloat)ratio;
- (void)applyTileLayout:(GTGuestTileLayout)layout;
- (void)resetToCenterSmallWindow;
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

@interface GTGuestLayoutMenuController : UIViewController <UIPopoverPresentationControllerDelegate>
@property (nonatomic, weak) GTGuestWindowController *target;
@property (nonatomic, assign) GTGuestTileLayout selectedLayout;
@property (nonatomic, assign) CGFloat initialScaleRatio;
@property (nonatomic, assign) BOOL showsWindowActions;
@property (nonatomic, strong) UILabel *scaleValueLabel;
@end

@implementation GTGuestLayoutMenuController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;
    stack.alignment = UIStackViewAlignmentFill;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:14.0],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-14.0],
        [stack.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:12.0],
        [stack.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-12.0]
    ]];

    [stack addArrangedSubview:[self groupWithTitle:@"半屏填充"
                                             row:[self presetRowWithLayouts:@[
                                                 @(GTGuestTileLayoutLeft),
                                                 @(GTGuestTileLayoutRight),
                                                 @(GTGuestTileLayoutTop),
                                                 @(GTGuestTileLayoutBottom)
                                             ]]]];
    [stack addArrangedSubview:[self groupWithTitle:@"1/4 屏填充"
                                             row:[self presetRowWithLayouts:@[
                                                 @(GTGuestTileLayoutTopLeft),
                                                 @(GTGuestTileLayoutTopRight),
                                                 @(GTGuestTileLayoutBottomLeft),
                                                 @(GTGuestTileLayoutBottomRight)
                                             ]]]];

    UILabel *scaleTitle = [[UILabel alloc] init];
    scaleTitle.text = @"显示比例";
    scaleTitle.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    scaleTitle.textColor = UIColor.secondaryLabelColor;
    [scaleTitle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UISlider *slider = [[UISlider alloc] init];
    slider.minimumValue = 0.5;
    slider.maximumValue = 2.0;
    slider.continuous = YES;
    slider.value = MAX(0.5, MIN(2.0, self.initialScaleRatio));
    slider.minimumTrackTintColor = UIColor.systemBlueColor;
    slider.accessibilityLabel = @"应用显示比例";
    [slider addTarget:self action:@selector(scaleChanged:) forControlEvents:UIControlEventValueChanged];

    self.scaleValueLabel = [[UILabel alloc] init];
    self.scaleValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightMedium];
    self.scaleValueLabel.textAlignment = NSTextAlignmentRight;
    self.scaleValueLabel.textColor = UIColor.secondaryLabelColor;
    self.scaleValueLabel.text = [NSString stringWithFormat:@"%ld%%", (long)lroundf(slider.value * 100.0f)];
    [self.scaleValueLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.scaleValueLabel.widthAnchor constraintEqualToConstant:42.0].active = YES;
    slider.accessibilityValue = self.scaleValueLabel.text;

    UIStackView *scaleRow = [[UIStackView alloc] initWithArrangedSubviews:@[scaleTitle, slider, self.scaleValueLabel]];
    scaleRow.axis = UILayoutConstraintAxisHorizontal;
    scaleRow.spacing = 8.0;
    scaleRow.alignment = UIStackViewAlignmentCenter;
    [scaleRow.heightAnchor constraintEqualToConstant:32.0].active = YES;
    [stack addArrangedSubview:scaleRow];

    UIButton *restoreButton = [self menuButtonWithTitle:@"还原窗口" symbol:@"arrow.down.right.and.arrow.up.left" identifier:@"gtGuestRestoreWindow"];
    [restoreButton addTarget:self action:@selector(restoreWindowTapped) forControlEvents:UIControlEventTouchUpInside];
    UIButton *hideBarButton = [self menuButtonWithTitle:@"隐藏标题栏" symbol:@"eye.slash" identifier:@"gtGuestHideTitleBar"];
    [hideBarButton addTarget:self action:@selector(hideTitleBarTapped) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *barRow = [[UIStackView alloc] initWithArrangedSubviews:@[restoreButton, hideBarButton]];
    barRow.axis = UILayoutConstraintAxisHorizontal;
    barRow.spacing = 8.0;
    barRow.distribution = UIStackViewDistributionFillEqually;
    barRow.alignment = UIStackViewAlignmentFill;
    [barRow.heightAnchor constraintEqualToConstant:42.0].active = YES;
    [stack addArrangedSubview:barRow];

    if (self.showsWindowActions) {
        [stack addArrangedSubview:[self windowActionsGroup]];
    }

    self.preferredContentSize = CGSizeMake(296.0, self.showsWindowActions ? 330.0 : 258.0);
}

- (UIStackView *)windowActionsGroup {
    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 3.0;
    row.distribution = UIStackViewDistributionFillEqually;
    row.alignment = UIStackViewAlignmentFill;
    GTGuestWindowController *target = self.target;
    BOOL pseudo = [target isPseudoExclusiveMode];
    BOOL pip = [target isPiPModeActive];
    BOOL maximized = target.maximized;
    NSArray<NSDictionary<NSString *, id> *> *items = @[
        @{@"symbol": @"xmark", @"color": UIColor.systemRedColor, @"title": @"关闭窗口", @"action": @(6)},
        @{@"symbol": @"minus", @"color": UIColor.systemYellowColor, @"title": @"最小化", @"action": @(4)},
        @{@"symbol": (maximized ? @"arrow.down.right.and.arrow.up.left" : @"arrow.up.left.and.arrow.down.right"), @"color": UIColor.systemGreenColor, @"title": (maximized ? @"还原窗口" : @"最大化"), @"action": @(5)},
        @{@"symbol": @"viewfinder", @"color": UIColor.systemBlueColor, @"title": @"独占模式", @"action": @(1)},
        @{@"symbol": (pseudo ? @"arrow.down.right.and.arrow.up.left" : @"rectangle.inset.filled"), @"color": UIColor.systemIndigoColor, @"title": (pseudo ? @"退出伪独占模式" : @"进入伪独占模式"), @"action": @(2)},
        @{@"symbol": (pip ? @"pip.exit" : @"pip.enter"), @"color": UIColor.systemGrayColor, @"title": (pip ? @"退出画中画" : @"启用画中画"), @"action": @(3)}
    ];
    for (NSDictionary<NSString *, id> *item in items) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        UIImageConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
        [button setImage:[UIImage systemImageNamed:item[@"symbol"] withConfiguration:config] forState:UIControlStateNormal];
        button.tintColor = UIColor.whiteColor;
        button.backgroundColor = item[@"color"];
        button.layer.cornerRadius = 21.0;
        button.tag = [item[@"action"] integerValue];
        button.accessibilityLabel = item[@"title"];
        button.accessibilityIdentifier = [NSString stringWithFormat:@"gtGuestWindowAction%ld", (long)button.tag];
        [button.heightAnchor constraintEqualToConstant:42.0].active = YES;
        [button addTarget:self action:@selector(windowActionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:button];
    }
    UILabel *label = [[UILabel alloc] init];
    label.text = @"窗口操作";
    label.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    label.textColor = UIColor.secondaryLabelColor;
    UIStackView *group = [[UIStackView alloc] initWithArrangedSubviews:@[label, row]];
    group.axis = UILayoutConstraintAxisVertical;
    group.spacing = 6.0;
    group.alignment = UIStackViewAlignmentFill;
    return group;
}

- (UIButton *)menuButtonWithTitle:(NSString *)title symbol:(NSString *)symbol identifier:(NSString *)identifier {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.tintColor = UIColor.labelColor;
    button.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.8;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    button.backgroundColor = UIColor.tertiarySystemFillColor;
    button.layer.cornerRadius = 10.0;
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 8.0, 0, 8.0);
    button.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 5.0);
    button.accessibilityIdentifier = identifier;
    return button;
}

- (void)restoreWindowTapped {
    GTGuestWindowController *target = self.target;
    [self dismissViewControllerAnimated:NO completion:^{
        [target resetToCenterSmallWindow];
    }];
}

- (void)hideTitleBarTapped {
    GTGuestWindowController *target = self.target;
    [self dismissViewControllerAnimated:NO completion:^{
        [target setTitleBarHidden:YES];
    }];
}

- (void)windowActionTapped:(UIButton *)sender {
    GTGuestWindowController *target = self.target;
    NSInteger action = sender.tag;
    [self dismissViewControllerAnimated:NO completion:^{
        switch (action) {
            case 1: [target switchToFullscreen]; break;
            case 2: [target togglePseudoExclusive]; break;
            case 3: [target togglePiPMode]; break;
            case 4: [target minimizeWindow]; break;
            case 5: [target toggleMaximize]; break;
            case 6: [target closeWindow]; break;
            default: break;
        }
    }];
}

- (UIStackView *)groupWithTitle:(NSString *)title row:(UIView *)row {
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    label.textColor = UIColor.secondaryLabelColor;
    UIStackView *group = [[UIStackView alloc] initWithArrangedSubviews:@[label, row]];
    group.axis = UILayoutConstraintAxisVertical;
    group.spacing = 6.0;
    group.alignment = UIStackViewAlignmentFill;
    return group;
}

- (UIStackView *)presetRowWithLayouts:(NSArray<NSNumber *> *)layouts {
    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 8.0;
    row.distribution = UIStackViewDistributionFillEqually;
    row.alignment = UIStackViewAlignmentFill;
    for (NSNumber *number in layouts) {
        GTGuestTileLayout layout = (GTGuestTileLayout)number.integerValue;
        BOOL selected = layout == self.selectedLayout;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = layout;
        [button setImage:[self iconForLayout:layout] forState:UIControlStateNormal];
        button.tintColor = selected ? UIColor.systemBlueColor : UIColor.labelColor;
        button.backgroundColor = selected ? [UIColor.systemBlueColor colorWithAlphaComponent:0.14] : UIColor.clearColor;
        button.layer.cornerRadius = 8.0;
        button.imageView.contentMode = UIViewContentModeCenter;
        button.accessibilityLabel = [self titleForLayout:layout];
        button.accessibilityTraits = selected ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected) : UIAccessibilityTraitButton;
        button.accessibilityIdentifier = [NSString stringWithFormat:@"gtGuestLayout%ld", (long)layout];
        [button.heightAnchor constraintEqualToConstant:42.0].active = YES;
        [button addTarget:self action:@selector(presetTapped:) forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:button];
    }
    return row;
}

- (NSString *)titleForLayout:(GTGuestTileLayout)layout {
    switch (layout) {
        case GTGuestTileLayoutLeft: return @"左半屏";
        case GTGuestTileLayoutRight: return @"右半屏";
        case GTGuestTileLayoutTop: return @"上半屏";
        case GTGuestTileLayoutBottom: return @"下半屏";
        case GTGuestTileLayoutTopLeft: return @"左上四分之一屏";
        case GTGuestTileLayoutTopRight: return @"右上四分之一屏";
        case GTGuestTileLayoutBottomLeft: return @"左下四分之一屏";
        case GTGuestTileLayoutBottomRight: return @"右下四分之一屏";
        default: return @"窗口布局";
    }
}

- (UIImage *)iconForLayout:(GTGuestTileLayout)layout {
    CGSize size = CGSizeMake(34.0, 26.0);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull context) {
        CGRect outer = CGRectInset(context.format.bounds, 2.0, 2.0);
        UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:outer cornerRadius:4.5];
        frame.lineWidth = 1.5;
        [[UIColor colorWithWhite:1.0 alpha:1.0] setStroke];
        [frame stroke];
        CGRect inner = CGRectInset(outer, 4.0, 4.0);
        CGFloat halfW = inner.size.width * 0.46;
        CGFloat halfH = inner.size.height * 0.46;
        CGRect fill = CGRectZero;
        switch (layout) {
            case GTGuestTileLayoutLeft:
                fill = CGRectMake(inner.origin.x, inner.origin.y, halfW, inner.size.height);
                break;
            case GTGuestTileLayoutRight:
                fill = CGRectMake(CGRectGetMaxX(inner) - halfW, inner.origin.y, halfW, inner.size.height);
                break;
            case GTGuestTileLayoutTop:
                fill = CGRectMake(inner.origin.x, inner.origin.y, inner.size.width, halfH);
                break;
            case GTGuestTileLayoutBottom:
                fill = CGRectMake(inner.origin.x, CGRectGetMaxY(inner) - halfH, inner.size.width, halfH);
                break;
            case GTGuestTileLayoutTopLeft:
                fill = CGRectMake(inner.origin.x, inner.origin.y, halfW, halfH);
                break;
            case GTGuestTileLayoutTopRight:
                fill = CGRectMake(CGRectGetMaxX(inner) - halfW, inner.origin.y, halfW, halfH);
                break;
            case GTGuestTileLayoutBottomLeft:
                fill = CGRectMake(inner.origin.x, CGRectGetMaxY(inner) - halfH, halfW, halfH);
                break;
            case GTGuestTileLayoutBottomRight:
                fill = CGRectMake(CGRectGetMaxX(inner) - halfW, CGRectGetMaxY(inner) - halfH, halfW, halfH);
                break;
            default:
                break;
        }
        if (!CGRectIsEmpty(fill)) {
            [[UIColor colorWithWhite:1.0 alpha:1.0] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:fill cornerRadius:1.5] fill];
        }
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self.target setTitleMenuExpanded:NO animated:YES];
}

- (void)presetTapped:(UIButton *)sender {
    GTGuestTileLayout layout = (GTGuestTileLayout)sender.tag;
    GTGuestWindowController *target = self.target;
    [self dismissViewControllerAnimated:NO completion:^{
        [target applyTileLayout:layout];
    }];
}

- (void)scaleChanged:(UISlider *)slider {
    CGFloat rounded = roundf(slider.value * 100.0f) / 100.0f;
    if (fabs(slider.value - rounded) > 0.0001) {
        slider.value = rounded;
    }
    NSString *text = [NSString stringWithFormat:@"%ld%%", (long)lroundf(rounded * 100.0f)];
    self.scaleValueLabel.text = text;
    slider.accessibilityValue = text;
    [self.target setGuestScaleRatio:rounded];
}

- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller {
    return UIModalPresentationNone;
}

- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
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

@interface GTGuestOverlayWindow : UIWindow
@end

@implementation GTGuestOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.userInteractionEnabled || self.hidden || self.alpha <= 0.01) return nil;
    for (UIView *subview in self.subviews.reverseObjectEnumerator) {
        CGPoint local = [subview convertPoint:point fromView:self];
        UIView *hit = [subview hitTest:local withEvent:event];
        if (hit) return hit;
    }
    return nil;
}
@end

@interface GTGuestOverlayRootView : UIView
@end

@implementation GTGuestOverlayRootView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.userInteractionEnabled || self.hidden || self.alpha <= 0.01) return nil;
    for (UIView *subview in self.subviews.reverseObjectEnumerator) {
        CGPoint local = [subview convertPoint:point fromView:self];
        UIView *hit = [subview hitTest:local withEvent:event];
        if (hit) return hit;
    }
    return nil;
}
@end

@interface GTGuestOverlayViewController : UIViewController
@end

@implementation GTGuestOverlayViewController
- (void)loadView {
    GTGuestOverlayRootView *view = [[GTGuestOverlayRootView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    view.backgroundColor = UIColor.clearColor;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view = view;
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
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    CGFloat inset = MAX(1.5, side * 0.11);
    CGFloat disc = MAX(0.0, side - inset * 2.0);
    self.discLayer.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(inset, inset, disc, disc)].CGPath;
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
    if (dimmed) {
        self.discLayer.fillColor = [UIColor.systemGrayColor colorWithAlphaComponent:0.42].CGColor;
        self.iconView.tintColor = [UIColor.secondaryLabelColor colorWithAlphaComponent:0.75];
        self.iconView.alpha = 0.75;
        self.discLayer.opacity = 0.8;
    } else {
        self.discLayer.fillColor = self.discColor.CGColor;
        self.iconView.tintColor = UIColor.whiteColor;
        self.iconView.alpha = 1.0;
        self.discLayer.opacity = 1.0;
    }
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
        const CGFloat extra = 36.0;
        if (self.edgeSide == 1) {
            expanded.origin.x -= extra;
            expanded.size.width += extra;
        } else {
            expanded.size.width += extra;
        }
        expanded = CGRectInset(expanded, 0, -16.0);
        if (CGRectContainsPoint(expanded, point)) return self;
        return nil;
    }
    return [super hitTest:point withEvent:event];
}
@end

@interface GTGuestWindowManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, GTGuestWindowController *> *controllers;
@property (nonatomic, strong) NSMutableArray<NSString *> *containerOrder;
@property (nonatomic, strong, nullable) UIWindow *overlayWindow;
@property (nonatomic, strong, nullable) GTGuestOverlayViewController *overlayViewController;
@property (nonatomic, strong) UIView *dockView;
@property (nonatomic, strong) UIStackView *dockStack;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIButton *> *dockButtons;
@property (nonatomic, assign) BOOL dockCollapsed;
@property (nonatomic, assign) BOOL dockAutoCollapseScheduled;
@property (nonatomic, assign) NSInteger dockSide;
@property (nonatomic, assign) CGFloat dockCenterY;
@property (nonatomic, assign) CGFloat dockExpandedHeight;
@property (nonatomic, assign) NSInteger dockPanMode;
@property (nonatomic, assign) BOOL dockHiding;
@property (nonatomic, assign) NSInteger dockHideGeneration;
@property (nonatomic, copy, nullable) NSString *lastDockTappedContainer;
@property (nonatomic, assign) NSInteger dockPanStartSide;
@property (nonatomic, assign) CGFloat dockPanStartCenterY;
@property (nonatomic, assign) CGRect dockPanStartFrame;
@property (nonatomic, weak, nullable) GTGuestWindowController *focusedController;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *activeWindowRecords;
@property (nonatomic, copy, nullable) NSString *focusedContainerName;
@property (nonatomic, assign) BOOL restoringWindows;
@property (nonatomic, assign) BOOL restoreRetryScheduled;
@property (nonatomic, assign) BOOL hostInBackground;
@property (nonatomic, strong, nullable) NSDate *lastResumeFromBackground;
@property (nonatomic, strong) NSMutableSet<NSString *> *startingContainers;
- (BOOL)recentlyBackgrounded;
- (void)focusWindowController:(GTGuestWindowController *)controller;
- (void)windowControllerDidMinimize:(GTGuestWindowController *)controller;
- (GTGuestWindowController *)frontmostVisibleController;
- (void)refreshDock;
- (void)bringWindowToFrontForContainer:(NSString *)containerFolderName;
- (BOOL)anyPseudoExclusiveWindow;
- (GTGuestWindowController *)frontmostWindowController;
- (void)dockMinimizeAllTapped;
- (void)dockShowAppListTapped;
- (void)handleDockPan:(UIPanGestureRecognizer *)gesture;
- (void)handleDockTap:(UITapGestureRecognizer *)gesture;
- (void)layoutDockAnimated:(BOOL)animated;
- (void)applyDockWidth:(CGFloat)width height:(CGFloat)height x:(CGFloat)x centerY:(CGFloat)centerY;
- (CGRect)dockAnchorRectForContainer:(NSString *)container inView:(UIView *)view;
- (void)presentDockController:(GTGuestWindowController *)controller;
- (CGAffineTransform)dockEdgeHideTransformForView:(UIView *)dock;
- (void)windowControllerDidStart:(GTGuestWindowController *)controller;
- (void)windowControllerDidClose:(GTGuestWindowController *)controller preserveRecord:(BOOL)preserveRecord;
- (void)updateActiveRecordForController:(GTGuestWindowController *)controller;
- (NSMutableArray<NSDictionary *> *)loadActiveWindowRecords;
- (NSInteger)indexOfActiveRecordForContainer:(NSString *)containerFolderName;
- (BOOL)guestBundleExistsForRecord:(NSDictionary *)record;
- (void)saveActiveWindowRecords;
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
        _dockHiding = NO;
        _dockHideGeneration = 0;
        _dockCenterY = 0;
        _dockExpandedHeight = 147.0;
        _startingContainers = [NSMutableSet set];
        _activeWindowRecords = [self loadActiveWindowRecords];
        _focusedContainerName = [NSUserDefaults.standardUserDefaults stringForKey:@"GTGuestFocusedWindow"];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleWindowAppearanceChanged:)
                                                     name:@"GTGuestWindowAppearanceDidChange"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleApplicationDidBecomeActive:)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleApplicationDidEnterBackground:)
                                                     name:UIApplicationDidEnterBackgroundNotification
                                                   object:nil];
    }
    return self;
}

- (void)handleApplicationDidEnterBackground:(NSNotification *)notification {
    self.hostInBackground = YES;
}

- (void)handleApplicationDidBecomeActive:(NSNotification *)notification {
    if (self.hostInBackground) {
        self.hostInBackground = NO;
        self.lastResumeFromBackground = [NSDate date];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf restoreWindowsIfNeeded];
    });
}

- (BOOL)recentlyBackgrounded {
    if (self.hostInBackground) return YES;
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return YES;
    return self.lastResumeFromBackground != nil &&
           -[self.lastResumeFromBackground timeIntervalSinceNow] < 10.0;
}

- (NSMutableArray<NSDictionary *> *)loadActiveWindowRecords {
    NSArray *stored = [NSUserDefaults.standardUserDefaults arrayForKey:@"GTGuestActiveWindows"];
    NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
    for (id item in stored) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *record = (NSDictionary *)item;
        NSString *displayName = record[@"displayName"];
        NSString *bundleFolderName = record[@"bundleFolderName"];
        NSString *containerFolderName = record[@"containerFolderName"];
        NSString *homePath = record[@"homePath"];
        if (![displayName isKindOfClass:NSString.class] ||
            ![bundleFolderName isKindOfClass:NSString.class] || bundleFolderName.length == 0 ||
            ![containerFolderName isKindOfClass:NSString.class] || containerFolderName.length == 0 ||
            ![homePath isKindOfClass:NSString.class] || homePath.length == 0) continue;
        [records addObject:@{
            @"displayName": displayName,
            @"bundleFolderName": bundleFolderName,
            @"containerFolderName": containerFolderName,
            @"homePath": homePath,
            @"minimized": @([record[@"minimized"] boolValue])
        }];
    }
    return records;
}

- (NSInteger)indexOfActiveRecordForContainer:(NSString *)containerFolderName {
    if (containerFolderName.length == 0) return NSNotFound;
    for (NSInteger i = 0; i < self.activeWindowRecords.count; i++) {
        if ([self.activeWindowRecords[i][@"containerFolderName"] isEqualToString:containerFolderName]) return i;
    }
    return NSNotFound;
}

- (NSDictionary *)recordForController:(GTGuestWindowController *)controller {
    return @{
        @"displayName": controller.displayTitle ?: @"",
        @"bundleFolderName": controller.bundleFolderName ?: @"",
        @"containerFolderName": controller.containerFolderName ?: @"",
        @"homePath": controller.homePath ?: @"",
        @"minimized": @(controller.minimizedInDock)
    };
}

- (void)saveActiveWindowRecords {
    [NSUserDefaults.standardUserDefaults setObject:[self.activeWindowRecords copy] forKey:@"GTGuestActiveWindows"];
    if (self.focusedContainerName.length) {
        [NSUserDefaults.standardUserDefaults setObject:self.focusedContainerName forKey:@"GTGuestFocusedWindow"];
    } else {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"GTGuestFocusedWindow"];
    }
    [NSUserDefaults.standardUserDefaults synchronize];
}

- (void)windowControllerDidStart:(GTGuestWindowController *)controller {
    if (controller.containerFolderName.length == 0) return;
    NSDictionary *record = [self recordForController:controller];
    NSInteger index = [self indexOfActiveRecordForContainer:controller.containerFolderName];
    if (index == NSNotFound) {
        [self.activeWindowRecords addObject:record];
    } else {
        self.activeWindowRecords[index] = record;
    }
    if (self.focusedController == controller || self.focusedContainerName.length == 0) {
        self.focusedContainerName = controller.containerFolderName;
    }
    [self saveActiveWindowRecords];
    [NSNotificationCenter.defaultCenter postNotificationName:GTGuestWindowActivityDidChangeNotification object:nil];
}

- (void)updateActiveRecordForController:(GTGuestWindowController *)controller {
    if (controller.containerFolderName.length == 0) return;
    NSInteger index = [self indexOfActiveRecordForContainer:controller.containerFolderName];
    if (index == NSNotFound) return;
    self.activeWindowRecords[index] = [self recordForController:controller];
    [self saveActiveWindowRecords];
}

- (void)windowControllerDidClose:(GTGuestWindowController *)controller preserveRecord:(BOOL)preserveRecord {
    NSString *container = controller.containerFolderName;
    if (container.length) {
        [self.controllers removeObjectForKey:container];
        [self.containerOrder removeObject:container];
        [self.startingContainers removeObject:container];
    }
    if (self.focusedController == controller) {
        GTGuestWindowController *next = [self frontmostVisibleController];
        self.focusedController = next;
        for (GTGuestWindowController *candidate in self.controllers.allValues) {
            [candidate setFocused:(candidate == next)];
        }
    }
    if (!preserveRecord && container.length) {
        NSInteger index = [self indexOfActiveRecordForContainer:container];
        if (index != NSNotFound) [self.activeWindowRecords removeObjectAtIndex:index];
    }
    if ([self.focusedContainerName isEqualToString:container]) {
        self.focusedContainerName = preserveRecord ? container : (self.focusedController.containerFolderName ?: @"");
    }
    [self saveActiveWindowRecords];
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self refreshDock];
        });
    }
    [NSNotificationCenter.defaultCenter postNotificationName:GTGuestWindowActivityDidChangeNotification object:nil];
}

- (BOOL)hasOpenWindows {
    if (![NSThread isMainThread]) {
        __block BOOL result = NO;
        dispatch_sync(dispatch_get_main_queue(), ^{
            result = [self hasOpenWindows];
        });
        return result;
    }
    if (self.controllers.count > 0) return YES;
    NSInteger index = 0;
    BOOL changed = NO;
    BOOL found = NO;
    while (index < self.activeWindowRecords.count) {
        NSDictionary *record = self.activeWindowRecords[index];
        if ([self guestBundleExistsForRecord:record]) {
            found = YES;
            index += 1;
        } else {
            [self.activeWindowRecords removeObjectAtIndex:index];
            changed = YES;
        }
    }
    if (changed) [self saveActiveWindowRecords];
    return found;
}

- (BOOL)guestBundleExistsForRecord:(NSDictionary *)record {
    NSString *homePath = record[@"homePath"];
    NSString *bundleFolderName = record[@"bundleFolderName"];
    if (homePath.length == 0 || bundleFolderName.length == 0) return NO;
    NSString *path = [[homePath stringByAppendingPathComponent:@"Documents/Applications"]
        stringByAppendingPathComponent:bundleFolderName];
    return [[NSFileManager defaultManager] fileExistsAtPath:path];
}

- (void)restoreWindowsIfNeeded {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self restoreWindowsIfNeeded]; });
        return;
    }
    if (self.restoringWindows) return;
    UIApplicationState state = UIApplication.sharedApplication.applicationState;
    if (state == UIApplicationStateBackground) return;
    NSArray<NSDictionary *> *snapshot = [self.activeWindowRecords copy];
    if (snapshot.count == 0) return;
    // The host's scene must have a window before guest scenes can be hosted.
    if (![self keyWindow]) {
        if (!self.restoreRetryScheduled) {
            self.restoreRetryScheduled = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                weakSelf.restoreRetryScheduled = NO;
                [weakSelf restoreWindowsIfNeeded];
            });
        }
        return;
    }

    NSMutableArray<NSDictionary *> *toLaunch = [NSMutableArray array];
    BOOL changed = NO;
    for (NSDictionary *record in snapshot) {
        NSString *container = record[@"containerFolderName"];
        if (container.length == 0) continue;
        if (self.controllers[container] != nil) continue;
        if ([self.startingContainers containsObject:container]) continue;
        if (![self guestBundleExistsForRecord:record]) {
            NSInteger index = [self indexOfActiveRecordForContainer:container];
            if (index != NSNotFound) {
                [self.activeWindowRecords removeObjectAtIndex:index];
                changed = YES;
            }
            continue;
        }
        [toLaunch addObject:record];
    }
    if (changed) {
        [self saveActiveWindowRecords];
        [NSNotificationCenter.defaultCenter postNotificationName:GTGuestWindowActivityDidChangeNotification object:nil];
    }
    if (toLaunch.count == 0) {
        [self refreshDock];
        return;
    }

    self.restoringWindows = YES;
    NSString *desiredFocus = self.focusedContainerName;
    __block NSInteger pending = (NSInteger)toLaunch.count;
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *record in toLaunch) {
        NSString *container = record[@"containerFolderName"];
        [self.startingContainers addObject:container];
        BOOL minimized = [record[@"minimized"] boolValue];
        [self launchGuestWithDisplayName:record[@"displayName"] ?: @""
                        bundleFolderName:record[@"bundleFolderName"]
                     containerFolderName:container
                                homePath:record[@"homePath"]
                               launchURL:nil
                              completion:^(NSError * _Nullable error) {
            GTGuestWindowManager *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf.startingContainers removeObject:container];
            GTGuestWindowController *controller = strongSelf.controllers[container];
            if (error || !controller) {
                NSInteger index = [strongSelf indexOfActiveRecordForContainer:container];
                if (index != NSNotFound) {
                    [strongSelf.activeWindowRecords removeObjectAtIndex:index];
                    [strongSelf saveActiveWindowRecords];
                    [NSNotificationCenter.defaultCenter postNotificationName:GTGuestWindowActivityDidChangeNotification object:nil];
                }
            } else {
                controller.preserveActiveRecord = NO;
                if (minimized) {
                    controller.minimizedInDock = YES;
                    controller.view.hidden = YES;
                    [strongSelf updateActiveRecordForController:controller];
                    if (strongSelf.focusedController == controller) {
                        strongSelf.focusedController = [strongSelf frontmostVisibleController];
                    }
                } else {
                    controller.minimizedInDock = NO;
                    controller.view.hidden = NO;
                    [strongSelf updateActiveRecordForController:controller];
                }
                [strongSelf refreshDock];
            }
            pending -= 1;
            if (pending <= 0) {
                strongSelf.restoringWindows = NO;
                GTGuestWindowController *focus = desiredFocus.length ? strongSelf.controllers[desiredFocus] : nil;
                if (!focus) focus = [strongSelf frontmostVisibleController];
                if (focus) [strongSelf focusWindowController:focus];
                [strongSelf refreshDock];
            }
        }];
    }
}

- (void)handleWindowAppearanceChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (GTGuestWindowController *controller in self.controllers.allValues) {
            [controller refreshWindowCornerStyle];
        }
    });
}

- (BOOL)hasActiveWindowForContainer:(NSString *)containerFolderName {
    return containerFolderName.length && self.controllers[containerFolderName] != nil;
}

- (void)launchGuestWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath
                        completion:(void (^)(NSError * _Nullable))completion {
    [self launchGuestWithDisplayName:displayName
                    bundleFolderName:bundleFolderName
                 containerFolderName:containerFolderName
                            homePath:homePath
                           launchURL:nil
                          completion:completion];
}

- (void)launchGuestWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath
                         launchURL:(NSString *)launchURL
                        completion:(void (^)(NSError * _Nullable))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        GTGuestWindowController *existing = self.controllers[containerFolderName];
        if (existing) {
            [self bringWindowToFrontForContainer:containerFolderName];
            if (launchURL.length) [self openURL:launchURL forContainer:containerFolderName];
            if (completion) completion(nil);
            return;
        }
        if (launchURL.length) {
            [NSUserDefaults.standardUserDefaults setObject:launchURL forKey:@"launchAppUrlScheme"];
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

- (BOOL)openURL:(NSString *)urlString forContainer:(NSString *)containerFolderName {
    if (!urlString.length || !containerFolderName.length) return NO;
    GTGuestWindowController *controller = self.controllers[containerFolderName];
    if (!controller || !controller.appSceneVC) return NO;
    [self bringWindowToFrontForContainer:containerFolderName];
    [controller.appSceneVC openURLScheme:urlString];
    return YES;
}

- (UIWindow *)guestOverlayWindow {
    UIWindow *hostWindow = [self keyWindow];
    if (!hostWindow) return nil;
    UIWindowScene *scene = hostWindow.windowScene;
    if (!scene) return nil;
    if (self.overlayWindow && self.overlayWindow.windowScene == scene) {
        return self.overlayWindow;
    }
    if (!self.overlayViewController) {
        self.overlayViewController = [[GTGuestOverlayViewController alloc] initWithNibName:nil bundle:nil];
    }
    UIWindow *overlay = [[GTGuestOverlayWindow alloc] initWithWindowScene:scene];
    overlay.frame = scene.coordinateSpace.bounds;
    overlay.backgroundColor = UIColor.clearColor;
    overlay.windowLevel = UIWindowLevelNormal + 1.0;
    overlay.rootViewController = self.overlayViewController;
    overlay.hidden = NO;
    self.overlayWindow = overlay;
    return overlay;
}

- (UIViewController *)hostViewController {
    UIWindow *overlay = [self guestOverlayWindow];
    if (overlay.rootViewController) return overlay.rootViewController;
    UIWindow *window = [self keyWindow];
    UIViewController *root = window.rootViewController;
    if (!root) {
        UIViewController *fallback = [UIViewController new];
        window.rootViewController = fallback;
        return fallback;
    }
    return root;
}

- (UIWindow *)keyWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) {
            if (window != self.overlayWindow && window.isKeyWindow) return window;
        }
        for (UIWindow *window in windowScene.windows) {
            if (window != self.overlayWindow) return window;
        }
    }
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window != self.overlayWindow) return window;
    }
    return nil;
}

- (UIWindow *)dockHostWindow {
    UIWindow *overlay = [self guestOverlayWindow];
    return overlay ?: [self keyWindow];
}

- (CGRect)dockAnchorRectForContainer:(NSString *)container inView:(UIView *)view {
    if (!view) return CGRectZero;
    if (!self.dockCollapsed) {
        UIButton *button = container.length ? self.dockButtons[container] : nil;
        if (button && button.window) {
            CGRect rect = [button convertRect:button.bounds toView:view];
            if (!CGRectIsEmpty(rect) && rect.size.width > 1.0 && rect.size.height > 1.0 &&
                isfinite(rect.origin.x) && isfinite(rect.origin.y)) {
                return rect;
            }
        }
    }
    if (self.dockView && self.dockView.window) {
        CGRect rect = [self.dockView convertRect:self.dockView.bounds toView:view];
        if (!CGRectIsEmpty(rect) && rect.size.width > 1.0 && rect.size.height > 1.0) {
            return rect;
        }
    }
    CGRect bounds = view.bounds;
    CGFloat width = 38.0;
    CGFloat height = 38.0;
    CGFloat x = self.dockSide == 1 ? bounds.size.width - width - 4.0 : 4.0;
    return CGRectMake(x, CGRectGetMidY(bounds) - height / 2.0, width, height);
}

- (void)presentDockController:(GTGuestWindowController *)target {
    if (!target || self.controllers[target.containerFolderName] != target) return;
    target.minimizedInDock = NO;
    if (target.view.hidden) {
        target.view.hidden = NO;
        [self focusWindowController:target];
        [target animateGrowFromDockWithCompletion:nil];
    } else if (!target.pipMode) {
        [self focusWindowController:target];
        [target animateGrowFromDockWithCompletion:nil];
    } else {
        [self bringWindowToFrontForContainer:target.containerFolderName];
    }
    [self updateActiveRecordForController:target];
    [self refreshDock];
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
    controller.minimizedInDock = NO;
    controller.view.hidden = NO;
    [controller.view setNeedsLayout];
    [self focusWindowController:controller];
    [self updateActiveRecordForController:controller];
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
    UIWindow *window = [self dockHostWindow];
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

- (CGAffineTransform)dockEdgeHideTransformForView:(UIView *)dock {
    if (!dock || CGRectIsEmpty(dock.bounds)) return CGAffineTransformIdentity;
    CGRect frame = dock.frame;
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    CGFloat edgeX = self.dockSide == 1 ? CGRectGetMaxX(frame) : CGRectGetMinX(frame);
    CGAffineTransform translation = CGAffineTransformMakeTranslation(edgeX - center.x, 0.0);
    return CGAffineTransformScale(translation, 0.08, 0.16);
}

- (void)layoutDockAnimated:(BOOL)animated {
    UIWindow *window = [self dockHostWindow];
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
    UIWindow *window = [self dockHostWindow];
    if (!window) return;
    NSMutableArray<GTGuestWindowController *> *ordered = [NSMutableArray array];
    for (NSString *container in self.containerOrder) {
        GTGuestWindowController *controller = self.controllers[container];
        if (controller) [ordered addObject:controller];
    }
    if (ordered.count == 0) {
        if (!self.dockView) {
            [self.dockButtons removeAllObjects];
            return;
        }
        if (self.dockHiding) return;
        if (!self.dockView.superview) {
            [self.dockView removeFromSuperview];
            self.dockView = nil;
            self.dockStack = nil;
            [self.dockButtons removeAllObjects];
            return;
        }
        self.dockHiding = YES;
        NSInteger generation = ++self.dockHideGeneration;
        UIView *dock = self.dockView;
        dock.userInteractionEnabled = NO;
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.22 delay:0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            dock.transform = [weakSelf dockEdgeHideTransformForView:dock];
            dock.alpha = 0.0;
        } completion:^(BOOL finished) {
            if (weakSelf.dockHideGeneration != generation) return;
            weakSelf.dockHiding = NO;
            if (weakSelf.dockView == dock) {
                [dock removeFromSuperview];
                weakSelf.dockView = nil;
                weakSelf.dockStack = nil;
                [weakSelf.dockButtons removeAllObjects];
            }
        }];
        return;
    }
    if (self.dockHiding || self.dockView.transform.a != 1.0 || self.dockView.transform.d != 1.0 || self.dockView.alpha < 0.01) {
        self.dockHideGeneration += 1;
        self.dockHiding = NO;
        [self.dockView.layer removeAllAnimations];
        self.dockView.transform = CGAffineTransformIdentity;
        self.dockView.alpha = 1.0;
        self.dockView.userInteractionEnabled = YES;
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
    UIWindow *window = [self dockHostWindow];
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
            if (hypot(translation.x, translation.y) < 5.0) return;
            self.dockPanMode = 1;
        }
        CGFloat width = MAX(CGRectGetWidth(self.dockPanStartFrame), 1.0);
        CGFloat height = MAX(CGRectGetHeight(self.dockPanStartFrame), 1.0);
        CGFloat centerX = CGRectGetMidX(self.dockPanStartFrame) + translation.x;
        CGFloat centerY = CGRectGetMidY(self.dockPanStartFrame) + translation.y;
        CGFloat x = MAX(0.0, MIN(screenWidth - width, centerX - width / 2.0));
        [self applyDockWidth:width height:height x:x centerY:centerY];
        return;
    }
    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        NSInteger mode = self.dockPanMode;
        self.dockPanMode = 0;
        CGRect frame = self.dockView.frame;
        CGFloat centerX = CGRectGetMidX(frame);
        CGFloat centerY = CGRectGetMidY(frame);
        if (gesture.state == UIGestureRecognizerStateCancelled) {
            self.dockCenterY = centerY;
            [self layoutDockAnimated:YES];
            return;
        }
        if (self.dockCollapsed && hypot(translation.x, translation.y) < 9.0) {
            self.dockCenterY = self.dockPanStartCenterY;
            self.dockAutoCollapseScheduled = YES;
            self.dockCollapsed = NO;
            [self layoutDockAnimated:YES];
            return;
        }
        if (mode == 0) {
            self.dockCenterY = centerY;
            [self layoutDockAnimated:YES];
            return;
        }
        BOOL wasCollapsed = self.dockCollapsed;
        if (wasCollapsed) {
            BOOL crossed = self.dockPanStartSide == 1 ? (centerX < screenWidth / 2.0) : (centerX > screenWidth / 2.0);
            CGFloat inward = self.dockPanStartSide == 1 ? -translation.x : translation.x;
            CGFloat inwardVelocity = self.dockPanStartSide == 1 ? -velocity.x : velocity.x;
            if (crossed) {
                self.dockSide = -self.dockPanStartSide;
                self.dockCollapsed = YES;
            } else if (inward > 12.0 || inwardVelocity > 220.0) {
                self.dockSide = self.dockPanStartSide;
                self.dockCollapsed = NO;
            } else {
                self.dockSide = self.dockPanStartSide;
                self.dockCollapsed = YES;
            }
        } else {
            CGFloat outward = self.dockPanStartSide == 1 ? translation.x : -translation.x;
            CGFloat outwardVelocity = self.dockPanStartSide == 1 ? velocity.x : -velocity.x;
            if (outward > 18.0 || outwardVelocity > 320.0) {
                self.dockSide = self.dockPanStartSide;
                self.dockCollapsed = YES;
            } else {
                self.dockSide = centerX < screenWidth / 2.0 ? -1 : 1;
                self.dockCollapsed = NO;
            }
        }
        self.dockCenterY = centerY;
        [self layoutDockAnimated:YES];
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
    if (controller.containerFolderName.length) {
        self.focusedContainerName = controller.containerFolderName;
        [self saveActiveWindowRecords];
    }
    for (GTGuestWindowController *candidate in self.controllers.allValues) {
        [candidate setFocused:(candidate == controller)];
    }
}

- (void)windowControllerDidMinimize:(GTGuestWindowController *)controller {
    [self updateActiveRecordForController:controller];
    if (self.focusedController != controller) return;
    GTGuestWindowController *next = [self frontmostVisibleController];
    self.focusedController = next;
    if (next) {
        self.focusedContainerName = next.containerFolderName;
        [self saveActiveWindowRecords];
    }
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
    GTGuestWindowController *target = self.controllers[container];
    if (!target) return;
    GTGuestWindowController *current = self.focusedController;
    BOOL repeatSameIcon = [self.lastDockTappedContainer isEqualToString:container];
    self.lastDockTappedContainer = container;
    if (current == target) {
        if (!target.view.hidden && !target.pipMode && !target.dockAnimating) {
            [target minimizeWindow];
        } else if (target.view.hidden) {
            [self presentDockController:target];
        } else {
            [self bringWindowToFrontForContainer:container];
        }
        return;
    }
    if (repeatSameIcon && target.view.hidden && !target.dockAnimating) {
        [self presentDockController:target];
        return;
    }
    if (current && !current.view.hidden && !current.pipMode && !current.dockAnimating) {
        if (!target.view.hidden && !target.pipMode) {
            target.view.hidden = YES;
        }
        __weak typeof(self) weakSelf = self;
        [current minimizeToDockAnimatedWithCompletion:^{
            current.view.hidden = YES;
            [weakSelf windowControllerDidMinimize:current];
            [weakSelf presentDockController:target];
        }];
        return;
    }
    [self presentDockController:target];
}

- (void)dockButtonLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIView *view = gesture.view;
    NSString *container = view.accessibilityIdentifier;
    GTGuestWindowController *controller = container.length ? self.controllers[container] : nil;
    if (!controller) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:controller.displayTitle
                                                                   message:@"窗口操作与快捷布局"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [alert addAction:GTGuestAction(@"切换到该应用", @"arrow.up.forward.app", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        [weakSelf bringWindowToFrontForContainer:container];
    })];
    [alert addAction:GTGuestAction(@"还原中心小窗", @"arrow.down.right.and.arrow.up.left", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        [controller resetToCenterSmallWindow];
        [weakSelf bringWindowToFrontForContainer:container];
    })];
    BOOL titleHidden = controller.titleBarHidden;
    [alert addAction:GTGuestAction(titleHidden ? @"显示标题栏" : @"隐藏标题栏", titleHidden ? @"eye" : @"eye.slash", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        [weakSelf bringWindowToFrontForContainer:container];
        [controller setTitleBarHidden:!titleHidden];
    })];
    BOOL pip = [controller isPiPModeActive];
    [alert addAction:GTGuestAction(pip ? @"退出画中画模式" : @"进入画中画模式", pip ? @"pip.exit" : @"pip.enter", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        [controller togglePiPMode];
    })];
    BOOL pseudo = [controller isPseudoExclusiveMode];
    [alert addAction:GTGuestAction(pseudo ? @"退出全屏模式" : @"进入全屏模式", pseudo ? @"arrow.down.right.and.arrow.up.left" : @"rectangle.inset.filled", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        [controller togglePseudoExclusive];
    })];
    [alert addAction:GTGuestAction(@"进入独占模式", @"viewfinder", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [controller switchToFullscreen];
        });
    })];
    BOOL maximized = controller.maximized;
    [alert addAction:GTGuestAction(maximized ? @"还原窗口" : @"最大化窗口", maximized ? @"arrow.down.right.and.arrow.up.left" : @"arrow.up.left.and.arrow.down.right", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        if ([controller isPseudoExclusiveMode]) {
            [controller setPseudoExclusiveMode:NO];
        }
        [weakSelf bringWindowToFrontForContainer:container];
        [controller toggleMaximize];
    })];
    [alert addAction:GTGuestAction(@"最小化窗口", @"minus.circle", UIAlertActionStyleDefault, ^(UIAlertAction * _Nonnull action) {
        [controller minimizeWindow];
    })];
    [alert addAction:GTGuestAction(@"关闭应用", @"xmark.circle.fill", UIAlertActionStyleDestructive, ^(UIAlertAction * _Nonnull action) {
        [weakSelf closeWindowForContainer:container];
    })];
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
        _titleBarHidden = NO;
        _tiledLayout = GTGuestTileLayoutNone;
        NSString *identity = _containerFolderName.length ? _containerFolderName : _bundleFolderName;
        NSString *scaleKey = [NSString stringWithFormat:@"GTGuestWindowScale.%@", identity ?: @"default"];
        double storedScale = [NSUserDefaults.standardUserDefaults doubleForKey:scaleKey];
        _scaleRatio = storedScale > 0.0 ? MAX(0.5, MIN(2.0, storedScale)) : 1.0;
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
    _windowView.layer.cornerRadius = [self normalWindowCornerRadius];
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

    _headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, initial.size.width, GTGuestHeaderHeight)];
    _headerView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _headerView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleBottomMargin;
    _headerView.layer.cornerRadius = [self normalWindowCornerRadius];
    if (@available(iOS 11.0, *)) {
        _headerView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    }
    _headerView.clipsToBounds = YES;
    [_windowView addSubview:_headerView];

    _titlePillView = [[UIView alloc] initWithFrame:CGRectMake(70, 4, initial.size.width - 180, GTGuestHeaderHeight - 8)];
    _titlePillView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _titlePillView.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.08];
    _titlePillView.layer.cornerRadius = 12.0;
    _titlePillView.layer.cornerCurve = kCACornerCurveContinuous;
    _titlePillView.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
    _titlePillView.layer.borderColor = [UIColor.separatorColor colorWithAlphaComponent:0.6].CGColor;
    _titlePillView.userInteractionEnabled = YES;
    _titlePillView.isAccessibilityElement = YES;
    _titlePillView.accessibilityTraits = UIAccessibilityTraitButton;
    _titlePillView.accessibilityLabel = [NSString stringWithFormat:@"%@，窗口布局菜单", _displayTitle];
    _titlePillView.accessibilityHint = @"点按打开布局与显示比例菜单";
    UITapGestureRecognizer *titleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(titleTapped)];
    titleTap.numberOfTapsRequired = 1;
    [_titlePillView addGestureRecognizer:titleTap];
    [_headerView addSubview:_titlePillView];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(8, 0, 80, GTGuestHeaderHeight - 8)];
    _titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _titleLabel.textColor = UIColor.labelColor;
    _titleLabel.text = _displayTitle;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.userInteractionEnabled = NO;
    _titleLabel.accessibilityElementsHidden = YES;
    [_titlePillView addSubview:_titleLabel];

    _titleChevronView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrowtriangle.right.fill"]];
    _titleChevronView.tintColor = UIColor.secondaryLabelColor;
    _titleChevronView.contentMode = UIViewContentModeScaleAspectFit;
    _titleChevronView.userInteractionEnabled = NO;
    [_titlePillView addSubview:_titleChevronView];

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
    _closeButton.accessibilityIdentifier = @"gtGuestHeaderClose";
    _minimizeButton.accessibilityIdentifier = @"gtGuestHeaderMinimize";
    _maximizeButton.accessibilityIdentifier = @"gtGuestHeaderMaximize";
    _fullscreenButton.accessibilityIdentifier = @"gtGuestHeaderFullscreen";
    _pseudoButton.accessibilityIdentifier = @"gtGuestHeaderPseudo";
    _menuButton.accessibilityIdentifier = @"gtGuestHeaderPiP";
    [self layoutHeaderButtons];

    UIPanGestureRecognizer *move = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleMove:)];
    [_headerView addGestureRecognizer:move];

    _contentContainer = [[UIView alloc] initWithFrame:CGRectMake(0, GTGuestHeaderHeight, initial.size.width, initial.size.height - GTGuestHeaderHeight)];
    _contentContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _contentContainer.backgroundColor = UIColor.blackColor;
    _contentContainer.clipsToBounds = YES;
    _contentContainer.layer.cornerRadius = [self normalWindowCornerRadius];
    _contentContainer.layer.cornerCurve = kCACornerCurveContinuous;
    if (@available(iOS 11.0, *)) {
        _contentContainer.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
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

- (BOOL)windowRoundCornersEnabled {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:@"sideload.windowCornerRadiusEnabled"];
    if ([value isKindOfClass:NSNumber.class]) return [value boolValue];
    return YES;
}

- (CGFloat)normalWindowCornerRadius {
    return [self windowRoundCornersEnabled] ? 14.0 : 0.0;
}

- (void)applyCornerRadius:(CGFloat)radius {
    _windowView.layer.cornerRadius = radius;
    _windowView.layer.cornerCurve = kCACornerCurveContinuous;
    _headerView.layer.cornerRadius = radius;
    _headerView.layer.cornerCurve = kCACornerCurveContinuous;
    _contentContainer.layer.cornerRadius = radius;
    _contentContainer.layer.cornerCurve = kCACornerCurveContinuous;
    [self updateCornerMasks];
}

- (void)updateCornerMasks {
    if (@available(iOS 11.0, *)) {
        _headerView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        if (_titleBarHidden && !_pseudoExclusive && !_maximized) {
            _contentContainer.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                                    kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        } else {
            // 标题栏可见时内容区只保留底部圆角，避免内容区顶部圆角在标题栏下方露出空隙。
            _contentContainer.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        }
    }
}

- (void)refreshWindowCornerStyle {
    CGFloat radius = (_pseudoExclusive || _maximized) ? 0.0 : [self normalWindowCornerRadius];
    [self applyCornerRadius:radius];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
}

- (void)applyNormalWindowChrome {
    self.view.backgroundColor = UIColor.clearColor;
    CGFloat radius = [self normalWindowCornerRadius];
    [self applyCornerRadius:radius];
    _windowView.layer.shadowOpacity = 0.22;
    _windowView.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
    _headerView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _resizeHandle.hidden = NO;
    _maximized = NO;
    [_maximizeButton setImage:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right.circle.fill"] forState:UIControlStateNormal];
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
        [self applyNormalWindowChrome];
    }
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateSceneFrameIfNeeded];
    });
}

- (CGRect)defaultCenterFrame {
    CGRect bounds = self.view.bounds;
    CGFloat width = MIN(340.0, MAX(240.0, bounds.size.width - 32.0));
    CGFloat height = MIN(520.0, MAX(300.0, bounds.size.height - 120.0));
    return CGRectMake((bounds.size.width - width) / 2.0,
                      MAX(60.0, (bounds.size.height - height) / 2.0),
                      width,
                      height);
}

- (CGRect)frameForTileLayout:(GTGuestTileLayout)layout {
    CGRect bounds = self.view.bounds;
    CGFloat width = bounds.size.width;
    CGFloat height = bounds.size.height;
    CGFloat halfW = width / 2.0;
    CGFloat halfH = height / 2.0;
    switch (layout) {
        case GTGuestTileLayoutLeft:
            return CGRectMake(0, 0, halfW, height);
        case GTGuestTileLayoutRight:
            return CGRectMake(halfW, 0, width - halfW, height);
        case GTGuestTileLayoutTop:
            return CGRectMake(0, 0, width, halfH);
        case GTGuestTileLayoutBottom:
            return CGRectMake(0, halfH, width, height - halfH);
        case GTGuestTileLayoutTopLeft:
            return CGRectMake(0, 0, halfW, halfH);
        case GTGuestTileLayoutTopRight:
            return CGRectMake(halfW, 0, width - halfW, halfH);
        case GTGuestTileLayoutBottomLeft:
            return CGRectMake(0, halfH, halfW, height - halfH);
        case GTGuestTileLayoutBottomRight:
            return CGRectMake(halfW, halfH, width - halfW, height - halfH);
        default:
            return [self defaultCenterFrame];
    }
}

- (void)applyTileLayout:(GTGuestTileLayout)layout {
    if (layout == GTGuestTileLayoutNone || _pipMode) return;
    [self focusSelf];
    if (_pseudoExclusive) {
        [self setPseudoExclusiveMode:NO];
    } else if (_maximized) {
        [self applyMaximizedState:NO];
    }
    _tiledLayout = layout;
    [self applyNormalWindowChrome];
    _windowView.frame = [self frameForTileLayout:layout];
    [self persistWindowState:@"small"];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    if (self.appSceneVC) self.appSceneVC.shouldSkipDebounceOnce = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateSceneFrameIfNeeded];
    });
}

- (void)resetToCenterSmallWindow {
    [self focusSelf];
    _titleBarHidden = NO;
    if (@available(iOS 16.0, *)) {
        if ([GTGuestPiPManager.shared isPiPWithController:self]) {
            [GTGuestPiPManager.shared stopPiP];
        }
    }
    if (_pipMode) [self unminimizeWindowPiP];
    _tiledLayout = GTGuestTileLayoutNone;
    if (_pseudoExclusive) {
        [self setPseudoExclusiveMode:NO];
    } else if (_maximized) {
        [self applyMaximizedState:NO];
    }
    self.view.hidden = NO;
    _windowView.alpha = 1.0;
    [self applyNormalWindowChrome];
    _windowView.frame = [self defaultCenterFrame];
    [self persistWindowState:@"small"];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    if (self.appSceneVC) self.appSceneVC.shouldSkipDebounceOnce = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateSceneFrameIfNeeded];
    });
}

- (void)setTitleMenuExpanded:(BOOL)expanded animated:(BOOL)animated {
    if (_titleChevronRotated == expanded) return;
    _titleChevronRotated = expanded;
    void (^apply)(void) = ^{
        self.titleChevronView.transform = expanded ? CGAffineTransformMakeRotation(M_PI_2) : CGAffineTransformIdentity;
    };
    if (animated) {
        [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:apply completion:nil];
    } else {
        apply();
    }
}

- (void)titleTapped {
    [self focusSelf];
    if (_pipMode) return;
    [self setTitleMenuExpanded:YES animated:YES];
    GTGuestLayoutMenuController *menu = [[GTGuestLayoutMenuController alloc] initWithNibName:nil bundle:nil];
    menu.target = self;
    menu.selectedLayout = _maximized ? GTGuestTileLayoutNone : _tiledLayout;
    menu.initialScaleRatio = [self guestScaleRatio];
    menu.showsWindowActions = [self isHeaderCompact];
    menu.modalPresentationStyle = UIModalPresentationPopover;
    UIPopoverPresentationController *popover = menu.popoverPresentationController;
    popover.sourceView = _titlePillView;
    popover.sourceRect = _titlePillView.bounds;
    popover.permittedArrowDirections = UIPopoverArrowDirectionUp | UIPopoverArrowDirectionDown;
    popover.delegate = menu;
    [self presentViewController:menu animated:YES completion:nil];
}


- (CGFloat)guestScaleRatio {
    if (self.appSceneVC) return MAX(0.5, MIN(2.0, self.appSceneVC.scaleRatio));
    return MAX(0.5, MIN(2.0, _scaleRatio));
}

- (void)setGuestScaleRatio:(CGFloat)ratio {
    CGFloat clamped = MAX(0.5, MIN(2.0, ratio));
    if (fabs(_scaleRatio - clamped) < 0.0001) return;
    _scaleRatio = clamped;
    NSString *identity = _containerFolderName.length ? _containerFolderName : _bundleFolderName;
    NSString *scaleKey = [NSString stringWithFormat:@"GTGuestWindowScale.%@", identity ?: @"default"];
    [NSUserDefaults.standardUserDefaults setDouble:clamped forKey:scaleKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    if (self.appSceneVC) {
        self.appSceneVC.scaleRatio = clamped;
    }
}

- (GTGuestTileLayout)tiledLayout {
    return _tiledLayout;
}

- (void)setTitleBarHidden:(BOOL)titleBarHidden {
    if (_titleBarHidden == titleBarHidden) return;
    _titleBarHidden = titleBarHidden;
    [self focusSelf];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    if (self.appSceneVC) self.appSceneVC.shouldSkipDebounceOnce = YES;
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
    button.imageView.contentMode = UIViewContentModeScaleAspectFit;
    button.frame = CGRectMake(0, 8, 28, 28);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_headerView addSubview:button];
    return button;
}

- (BOOL)usesTopSafeAreaForHeader {
    if (_pseudoExclusive || _titleBarHidden) return NO;
    if (_maximized) return YES;
    switch (_tiledLayout) {
        case GTGuestTileLayoutLeft:
        case GTGuestTileLayoutRight:
        case GTGuestTileLayoutTop:
        case GTGuestTileLayoutTopLeft:
        case GTGuestTileLayoutTopRight:
            return YES;
        default:
            return NO;
    }
}

- (BOOL)isHeaderCompact {
    return _headerView.bounds.size.width < GTGuestHeaderCompactWidth;
}

- (void)layoutHeaderButtons {
    CGFloat width = _windowView ? _windowView.bounds.size.width : _headerView.bounds.size.width;
    BOOL compact = width < GTGuestHeaderCompactWidth;
    CGFloat topInset = [self usesTopSafeAreaForHeader] ? MAX(0.0, self.view.safeAreaInsets.top) : 0.0;
    CGFloat buttonSize = GTGuestHeaderButtonSize;
    CGFloat buttonY = topInset + (GTGuestHeaderHeight - buttonSize) / 2.0;
    _closeButton.hidden = compact;
    _minimizeButton.hidden = compact;
    _maximizeButton.hidden = compact;
    _fullscreenButton.hidden = compact;
    _pseudoButton.hidden = compact;
    _menuButton.hidden = compact;
    if (compact) return;
    // 仿 macOS 窗口：左侧红/黄/绿三个操作按钮，右侧独占、画中画与伪独占三个圆形按钮。
    _closeButton.frame = CGRectMake(10.0, buttonY, buttonSize, buttonSize);
    _minimizeButton.frame = CGRectMake(40.0, buttonY, buttonSize, buttonSize);
    _maximizeButton.frame = CGRectMake(70.0, buttonY, buttonSize, buttonSize);
    _fullscreenButton.frame = CGRectMake(width - 102.0, buttonY, buttonSize, buttonSize);
    _pseudoButton.frame = CGRectMake(width - 70.0, buttonY, buttonSize, buttonSize);
    _menuButton.frame = CGRectMake(width - 38.0, buttonY, buttonSize, buttonSize);
}

- (void)layoutContentFrames {
    CGFloat width = _windowView.bounds.size.width;
    CGFloat height = _windowView.bounds.size.height;
    CGFloat topInset = 0.0;
    if (_pseudoExclusive || _titleBarHidden) {
        _headerView.hidden = YES;
        _headerView.frame = CGRectMake(0, 0, width, 0);
        _contentContainer.frame = CGRectMake(0, 0, width, height);
    } else {
        _headerView.hidden = NO;
        topInset = [self usesTopSafeAreaForHeader] ? MAX(0.0, self.view.safeAreaInsets.top) : 0.0;
        CGFloat headerHeight = GTGuestHeaderHeight + topInset;
        _headerView.frame = CGRectMake(0, 0, width, headerHeight);
        _contentContainer.frame = CGRectMake(0, headerHeight, width, MAX(0, height - headerHeight));
    }
    CGFloat headerWidth = _headerView.bounds.size.width;
    BOOL compact = headerWidth < GTGuestHeaderCompactWidth;
    CGFloat titleWidth = compact ? MAX(48.0, headerWidth - 24.0) : MAX(48.0, headerWidth - 204.0);
    CGFloat pillHeight = MAX(24.0, GTGuestHeaderHeight - 8.0);
    CGRect pillFrame = CGRectMake((headerWidth - titleWidth) / 2.0, topInset + (GTGuestHeaderHeight - pillHeight) / 2.0, titleWidth, pillHeight);
    _titlePillView.frame = pillFrame;
    _titlePillView.layer.cornerRadius = pillHeight / 2.0;
    _titleLabel.font = [UIFont systemFontOfSize:(compact ? 14.0 : 15.0) weight:UIFontWeightSemibold];
    _titleLabel.frame = CGRectMake(10.0, 0, MAX(20.0, titleWidth - 36.0), pillHeight);
    _titleChevronView.frame = CGRectMake(titleWidth - 23.0, (pillHeight - 10.0) / 2.0, 10.0, 10.0);
    _resizeHandle.frame = CGRectMake(width - 34.0, height - 34.0, 34.0, 34.0);
    [_resizeHandle setNeedsDisplay];
    [self updateCornerMasks];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutContentFrames];
    [self layoutHeaderButtons];
    [self updateSceneFrameIfNeeded];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self layoutContentFrames];
    [self layoutHeaderButtons];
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
    self.appSceneVC.scaleRatio = _scaleRatio;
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
    if (_maximized || _pipMode) return;
    if (gesture.state == UIGestureRecognizerStateBegan && _tiledLayout != GTGuestTileLayoutNone) {
        _tiledLayout = GTGuestTileLayoutNone;
        [self layoutContentFrames];
        [self layoutHeaderButtons];
        [self updateSceneFrameIfNeeded];
    }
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
    if (gesture.state == UIGestureRecognizerStateBegan && _tiledLayout != GTGuestTileLayoutNone) {
        _tiledLayout = GTGuestTileLayoutNone;
        [self layoutContentFrames];
        [self layoutHeaderButtons];
        [self updateSceneFrameIfNeeded];
    }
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

- (CGFloat)gtDockShrinkScaleForAnchor:(CGRect)anchor {
    CGRect frame = self.windowView.frame;
    if (CGRectIsEmpty(anchor) || frame.size.width < 2.0 || frame.size.height < 2.0) return 0.14;
    CGFloat sx = anchor.size.width / frame.size.width;
    CGFloat sy = anchor.size.height / frame.size.height;
    return MAX(0.10, MIN(0.24, MIN(sx, sy)));
}

- (CGAffineTransform)gtDockTransformForAnchor:(CGRect)anchor {
    CGRect frame = self.windowView.frame;
    if (CGRectIsEmpty(anchor) || CGRectIsEmpty(frame)) return CGAffineTransformIdentity;
    CGFloat scale = [self gtDockShrinkScaleForAnchor:anchor];
    CGPoint windowCenter = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    CGPoint anchorCenter = CGPointMake(CGRectGetMidX(anchor), CGRectGetMidY(anchor));
    CGAffineTransform translation = CGAffineTransformMakeTranslation(anchorCenter.x - windowCenter.x,
                                                                      anchorCenter.y - windowCenter.y);
    return CGAffineTransformScale(translation, scale, scale);
}

- (CGRect)gtCurrentDockAnchorRect {
    return [[GTGuestWindowManager shared] dockAnchorRectForContainer:_containerFolderName inView:self.view];
}

- (void)animateGrowFromDockWithCompletion:(void (^)(void))completion {
    if (_pipMode || !self.windowView) {
        self.view.hidden = NO;
        if (completion) completion();
        return;
    }
    self.dockAnimating = YES;
    self.view.hidden = NO;
    [self.view layoutIfNeeded];
    CGRect anchor = [self gtCurrentDockAnchorRect];
    self.windowView.layer.zPosition = 10;
    self.windowView.transform = [self gtDockTransformForAnchor:anchor];
    self.windowView.alpha = 0.12;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.30 delay:0
         usingSpringWithDamping:0.86 initialSpringVelocity:0.2
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        weakSelf.windowView.transform = CGAffineTransformIdentity;
        weakSelf.windowView.alpha = 1.0;
    } completion:^(BOOL finished) {
        weakSelf.windowView.transform = CGAffineTransformIdentity;
        weakSelf.windowView.alpha = 1.0;
        weakSelf.windowView.layer.zPosition = 0;
        weakSelf.dockAnimating = NO;
        [weakSelf.view setNeedsLayout];
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf updateSceneFrameIfNeeded];
        });
        if (completion) completion();
    }];
}

- (void)minimizeToDockAnimatedWithCompletion:(void (^)(void))completion {
    if (_pipMode || self.view.hidden || !self.windowView || !self.windowView.window || self.dockAnimating) {
        if (completion) completion();
        return;
    }
    self.dockAnimating = YES;
    CGRect anchor = [self gtCurrentDockAnchorRect];
    CGAffineTransform target = [self gtDockTransformForAnchor:anchor];
    self.windowView.layer.zPosition = 10;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.26 delay:0
                        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        weakSelf.windowView.transform = target;
        weakSelf.windowView.alpha = 0.10;
    } completion:^(BOOL finished) {
        weakSelf.windowView.transform = CGAffineTransformIdentity;
        weakSelf.windowView.alpha = 1.0;
        weakSelf.windowView.layer.zPosition = 0;
        weakSelf.dockAnimating = NO;
        if (completion) completion();
    }];
}

- (void)minimizeWindow {
    if (_pipMode || self.dockAnimating) return;
    [self focusSelf];
    __weak typeof(self) weakSelf = self;
    [self minimizeToDockAnimatedWithCompletion:^{
        weakSelf.minimizedInDock = YES;
        weakSelf.view.hidden = YES;
        [[GTGuestWindowManager shared] windowControllerDidMinimize:weakSelf];
    }];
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
        CGFloat radius = _prePseudoMaximized ? 0.0 : [self normalWindowCornerRadius];
        [self applyCornerRadius:radius];
        _windowView.layer.shadowOpacity = _prePseudoMaximized ? 0 : 0.22;
        _windowView.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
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
    [self layoutContentFrames];
    [self layoutHeaderButtons];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateSceneFrameIfNeeded];
    });
}

- (void)switchToFullscreen {
    [self focusSelf];
    if (self.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"进入独占模式？"
                                                                   message:@"会结束其他所有子应用进程，并重新以独占模式打开当前应用。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:GTGuestAction(@"取消", @"xmark", UIAlertActionStyleCancel, nil)];
    __weak typeof(self) weakSelf = self;
    [alert addAction:GTGuestAction(@"进入独占模式", @"viewfinder", UIAlertActionStyleDestructive, ^(UIAlertAction * _Nonnull action) {
        [weakSelf performSwitchToFullscreen];
    })];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)performSwitchToFullscreen {
    NSString *bundle = [_bundleFolderName copy];
    NSString *container = [_containerFolderName copy];
    NSString *home = [_homePath copy];
    [self.closeButton setEnabled:NO];
    [self.fullscreenButton setEnabled:NO];
    [self closeWindowImmediately];
    dispatch_async(dispatch_get_main_queue(), ^{
        [GTGuestRuntime relaunchIntoGuestWithBundleName:bundle
                                    containerFolderName:container
                                              homePath:home
                                             launchURL:nil];
    });
}

- (void)closeWindowImmediately {
    if (_closing) return;
    _closing = YES;
    if (self.appSceneVC) {
        [self.appSceneVC terminate];
    }
    [self cleanupWindow];
}

- (void)closeWindow {
    if (_closing) return;
    if (self.view.hidden || _pipMode || self.dockAnimating || !self.windowView.window) {
        [self closeWindowImmediately];
        return;
    }
    [self focusSelf];
    _closing = YES;
    __weak typeof(self) weakSelf = self;
    self.dockAnimating = NO;
    CGAffineTransform target = CGAffineTransformScale(CGAffineTransformIdentity, 0.10, 0.10);
    self.windowView.layer.zPosition = 10;
    [UIView animateWithDuration:0.24 delay:0
                        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        weakSelf.windowView.transform = target;
        weakSelf.windowView.alpha = 0.0;
    } completion:^(BOOL finished) {
        weakSelf.windowView.transform = CGAffineTransformIdentity;
        weakSelf.windowView.alpha = 1.0;
        weakSelf.windowView.layer.zPosition = 0;
        if (weakSelf.appSceneVC) [weakSelf.appSceneVC terminate];
        [weakSelf cleanupWindow];
    }];
}

- (void)cleanupWindow {
    [self persistCurrentWindowState];
    BOOL preserveRecord = self.preserveActiveRecord;
    self.preserveActiveRecord = NO;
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
    [[GTGuestWindowManager shared] windowControllerDidClose:self preserveRecord:preserveRecord];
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
            self.startedSuccessfully = YES;
            [[GTGuestWindowManager shared] windowControllerDidStart:self];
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
                self.appSceneVC.scaleRatio = MAX(0.5, MIN(2.0, scale.doubleValue));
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
        // A guest process ending while the host is in the background (usually
        // because iOS reclaimed it at the lock screen) keeps its window record:
        // the window and Dock entry are restored when the host returns. The
        // exit callback often lands just after the host becomes active again,
        // so the short grace period after a background stay counts too.
        BOOL preserve = self.startedSuccessfully && [[GTGuestWindowManager shared] recentlyBackgrounded];
        self.preserveActiveRecord = preserve;
        self.closing = YES;
        [self cleanupWindow];
        if (preserve) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[GTGuestWindowManager shared] restoreWindowsIfNeeded];
            });
        }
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
