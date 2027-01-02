#import "GTBackgroundKeepAlive.h"

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

NSNotificationName const GTGuestWindowActivityDidChangeNotification = @"GTGuestWindowActivityDidChangeNotification";

static void GTWriteLE16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFF);
    p[1] = (uint8_t)((v >> 8) & 0xFF);
}

static void GTWriteLE32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFF);
    p[1] = (uint8_t)((v >> 8) & 0xFF);
    p[2] = (uint8_t)((v >> 16) & 0xFF);
    p[3] = (uint8_t)((v >> 24) & 0xFF);
}

/// A short mono 16-bit PCM WAV of digital silence. AVAudioPlayer loops it, which
/// keeps the audio session active and playing without making a sound.
static NSData *GTSilentWAVData(void) {
    static NSData *data;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const uint32_t sampleRate = 8000;
        const uint16_t channels = 1;
        const uint16_t bitsPerSample = 16;
        const uint32_t frames = sampleRate / 4; // 0.25 s
        const uint32_t dataSize = frames * channels * (bitsPerSample / 8);
        NSMutableData *wav = [NSMutableData dataWithLength:44 + dataSize];
        uint8_t *p = wav.mutableBytes;
        memcpy(p, "RIFF", 4);
        GTWriteLE32(p + 4, 36 + dataSize);
        memcpy(p + 8, "WAVE", 4);
        memcpy(p + 12, "fmt ", 4);
        GTWriteLE32(p + 16, 16);
        GTWriteLE16(p + 20, 1); // PCM
        GTWriteLE16(p + 22, channels);
        GTWriteLE32(p + 24, sampleRate);
        GTWriteLE32(p + 28, sampleRate * channels * (bitsPerSample / 8));
        GTWriteLE16(p + 32, channels * (bitsPerSample / 8));
        GTWriteLE16(p + 34, bitsPerSample);
        memcpy(p + 36, "data", 4);
        GTWriteLE32(p + 40, dataSize);
        data = [wav copy];
    });
    return data;
}

@interface GTBackgroundKeepAlive ()
@property (nonatomic, assign) BOOL guestProcessGuard;
@property (nonatomic, assign) BOOL extensionGuard;
@property (nonatomic, assign) BOOL hostGuard;
@property (nonatomic, assign, readwrite) BOOL running;
@property (nonatomic, assign) BOOL wantsKeepAlive;
@property (nonatomic, strong, nullable) AVAudioPlayer *player;
@property (nonatomic, strong) NSMutableArray<id> *observers;
@property (nonatomic, assign) NSInteger retryGeneration;
@end

@implementation GTBackgroundKeepAlive

+ (instancetype)shared {
    static GTBackgroundKeepAlive *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [self new];
    });
    return instance;
}

- (instancetype)init {
    if (self = [super init]) {
        _observers = [NSMutableArray array];
    }
    return self;
}

#pragma mark - Installation

+ (void)installHostGuard {
    GTBackgroundKeepAlive *guard = self.shared;
    @synchronized (guard) {
        if (guard.hostGuard) return;
        guard.hostGuard = YES;
        [guard registerNotifications];
    }
}

+ (void)installGuestProcessGuard {
    GTBackgroundKeepAlive *guard = self.shared;
    @synchronized (guard) {
        if (guard.guestProcessGuard) return;
        guard.guestProcessGuard = YES;
        [guard registerNotifications];
    }
}

+ (void)installExtensionGuard {
    GTBackgroundKeepAlive *guard = self.shared;
    @synchronized (guard) {
        if (guard.extensionGuard) return;
        guard.extensionGuard = YES;
        [guard registerNotifications];
        guard.wantsKeepAlive = YES;
    }
    // Start after the extension's guest launch has returned to the run loop,
    // but before the host app can be locked. The player runs until this process
    // exits; the extension exists only for one guest window.
    __weak typeof(guard) weakGuard = guard;
    dispatch_async(dispatch_get_main_queue(), ^{
        GTBackgroundKeepAlive *strongGuard = weakGuard;
        if (!strongGuard) return;
        @synchronized (strongGuard) {
            strongGuard.wantsKeepAlive = YES;
        }
        if (![strongGuard startPlayerIfNeeded]) {
            [strongGuard scheduleRetryIfWanted];
        }
    });
}

- (void)registerNotifications {
    void (^add)(NSNotificationName, void (^)(NSNotification *)) = ^(NSNotificationName name, void (^handler)(NSNotification *)) {
        id token = [NSNotificationCenter.defaultCenter addObserverForName:name
                                                                   object:nil
                                                                    queue:[NSOperationQueue mainQueue]
                                                               usingBlock:handler];
        [self.observers addObject:token];
    };

    __weak typeof(self) weakSelf = self;
    add(UIApplicationDidEnterBackgroundNotification, ^(NSNotification *note) {
        [weakSelf handleDidEnterBackground];
    });
    add(UIApplicationWillEnterForegroundNotification, ^(NSNotification *note) {
        [weakSelf handleWillEnterForeground];
    });
    add(UIApplicationDidBecomeActiveNotification, ^(NSNotification *note) {
        [weakSelf handleWillEnterForeground];
    });
    add(UIApplicationWillTerminateNotification, ^(NSNotification *note) {
        [weakSelf handleWillEnterForeground];
    });
    add(GTGuestWindowActivityDidChangeNotification, ^(NSNotification *note) {
        [weakSelf windowActivityDidChange];
    });
    add(AVAudioSessionInterruptionNotification, ^(NSNotification *note) {
        [weakSelf handleAudioInterruption:note];
    });
    add(AVAudioSessionMediaServicesWereResetNotification, ^(NSNotification *note) {
        [weakSelf restartAfterReset];
    });
    add(AVAudioSessionRouteChangeNotification, ^(NSNotification *note) {
        [weakSelf handleRouteChange:note];
    });
}

#pragma mark - State

- (BOOL)shouldKeepAliveNow {
    if (self.guestProcessGuard || self.extensionGuard) return YES;
    if (!self.hostGuard) return NO;
    // Only the host target links GTGuestWindowManager; GTLiveProcess compiles
    // this file too, so look the manager up dynamically instead of referencing
    // its class symbol.
    Class managerClass = NSClassFromString(@"GTGuestWindowManager");
    if (!managerClass) return NO;
    SEL sharedSelector = NSSelectorFromString(@"shared");
    Class metaClass = object_getClass((id)managerClass);
    IMP sharedImplementation = class_getMethodImplementation(metaClass, sharedSelector);
    if (!sharedImplementation) return NO;
    id manager = ((id (*)(id, SEL))sharedImplementation)((id)managerClass, sharedSelector);
    if (!manager) return NO;
    SEL hasSelector = NSSelectorFromString(@"hasOpenWindows");
    IMP implementation = class_getMethodImplementation(managerClass, hasSelector);
    if (!implementation) return NO;
    return ((BOOL (*)(id, SEL))implementation)(manager, hasSelector);
}

- (BOOL)applicationInBackground {
    return UIApplication.sharedApplication.applicationState == UIApplicationStateBackground;
}

- (void)handleDidEnterBackground {
    @synchronized (self) {
        if (!self.guestProcessGuard && !self.hostGuard && !self.extensionGuard) return;
    }
    [self updateForCurrentState];
}

- (void)handleWillEnterForeground {
    if (self.extensionGuard) return;
    @synchronized (self) {
        self.wantsKeepAlive = NO;
        self.retryGeneration += 1;
    }
    [self stopPlayer];
}

- (void)windowActivityDidChange {
    if (!self.hostGuard) return;
    [self updateForCurrentState];
}

- (void)updateForCurrentState {
    BOOL shouldRun = NO;
    if (self.extensionGuard) {
        shouldRun = YES;
    } else if ([self applicationInBackground]) {
        shouldRun = [self shouldKeepAliveNow];
    }
    @synchronized (self) {
        self.wantsKeepAlive = shouldRun;
        if (shouldRun) {
            self.retryGeneration += 1;
        }
    }
    if (shouldRun) {
        [self startPlayerIfNeeded];
    } else {
        [self stopPlayer];
    }
}

#pragma mark - Player

- (BOOL)configureSession {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSError *error = nil;
    NSString *category = session.category;
    // Leave a guest's playback/record category alone; only give a process with
    // no audio app (a novel reader, the host before its first sound) playback
    // eligibility. Mixing keeps other apps' audio untouched.
    if (![category isEqualToString:AVAudioSessionCategoryPlayback] &&
        ![category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) {
        if (![session setCategory:AVAudioSessionCategoryPlayback
                             mode:AVAudioSessionModeDefault
                          options:AVAudioSessionCategoryOptionMixWithOthers
                            error:&error]) {
            NSLog(@"[GTKeepAlive] setCategory failed: %@", error);
            return NO;
        }
    }
    if (![session setActive:YES error:&error]) {
        NSLog(@"[GTKeepAlive] setActive failed: %@", error);
        return NO;
    }
    return YES;
}

- (BOOL)startPlayerIfNeeded {
    if (self.player.isPlaying) {
        self.running = YES;
        return YES;
    }
    if (![self configureSession]) return NO;
    if (!self.player) {
        NSError *error = nil;
        AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithData:GTSilentWAVData() error:&error];
        if (!player) {
            NSLog(@"[GTKeepAlive] player init failed: %@", error);
            return NO;
        }
        player.numberOfLoops = -1;
        player.volume = 1.0;
        if (![player prepareToPlay]) {
            NSLog(@"[GTKeepAlive] prepareToPlay failed");
            return NO;
        }
        self.player = player;
    }
    if (![self.player play]) {
        NSLog(@"[GTKeepAlive] play failed");
        return NO;
    }
    self.running = YES;
    NSLog(@"[GTKeepAlive] started (host=%@ guest=%@)", @(self.hostGuard), @(self.guestProcessGuard));
    return YES;
}

- (void)stopPlayer {
    if (self.player.isPlaying) {
        [self.player stop];
        NSLog(@"[GTKeepAlive] stopped");
    }
    self.running = NO;
}

- (void)scheduleRetryIfWanted {
    NSInteger generation;
    @synchronized (self) {
        if (!self.wantsKeepAlive) return;
        generation = ++self.retryGeneration;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        GTBackgroundKeepAlive *strongSelf = weakSelf;
        if (!strongSelf) return;
        @synchronized (strongSelf) {
            if (!strongSelf.wantsKeepAlive || strongSelf.retryGeneration != generation) return;
        }
        if (![strongSelf startPlayerIfNeeded]) {
            [strongSelf scheduleRetryIfWanted];
        }
    });
}

#pragma mark - Audio session events

- (void)handleAudioInterruption:(NSNotification *)note {
    NSNumber *typeNumber = note.userInfo[AVAudioSessionInterruptionTypeKey];
    AVAudioSessionInterruptionType type = (AVAudioSessionInterruptionType)typeNumber.unsignedIntegerValue;
    if (type == AVAudioSessionInterruptionTypeBegan) {
        // The session became inactive (a call or another interruption). Keep
        // wanting to run; the end of the interruption or a retry starts us again.
        self.running = NO;
        return;
    }
    if (type == AVAudioSessionInterruptionTypeEnded) {
        NSNumber *optionsNumber = note.userInfo[AVAudioSessionInterruptionOptionKey];
        AVAudioSessionInterruptionOptions options = (AVAudioSessionInterruptionOptions)optionsNumber.unsignedIntegerValue;
        if ((options & AVAudioSessionInterruptionOptionShouldResume) == 0) {
            // A silent player may not be advised to resume; still try while the
            // process is in the background and still wants to be kept alive.
        }
        BOOL wants;
        @synchronized (self) { wants = self.wantsKeepAlive; }
        if (!wants) return;
        if (![self startPlayerIfNeeded]) {
            [self scheduleRetryIfWanted];
        }
    }
}

- (void)handleRouteChange:(NSNotification *)note {
    NSNumber *reasonNumber = note.userInfo[AVAudioSessionRouteChangeReasonKey];
    AVAudioSessionRouteChangeReason reason = (AVAudioSessionRouteChangeReason)reasonNumber.unsignedIntegerValue;
    if (reason != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
    BOOL wants;
    @synchronized (self) { wants = self.wantsKeepAlive; }
    if (!wants) return;
    if (![self startPlayerIfNeeded]) {
        [self scheduleRetryIfWanted];
    }
}

- (void)restartAfterReset {
    @synchronized (self) {
        self.player = nil;
        self.running = NO;
    }
    BOOL wants;
    @synchronized (self) { wants = self.wantsKeepAlive; }
    if (wants && ![self startPlayerIfNeeded]) {
        [self scheduleRetryIfWanted];
    }
}

@end
