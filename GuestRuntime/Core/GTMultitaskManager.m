#import "GTMultitaskManager.h"

/// 记录正在运行的多窗口容器。

@implementation MultitaskManager
static NSMutableSet<NSString *> *GTMultitaskContainers;
+ (void)initialize {
    if (self == [MultitaskManager class]) {
        GTMultitaskContainers = [NSMutableSet set];
    }
}
+ (void)registerMultitaskContainerWithContainer:(NSString *)container {
    if (!container.length) return;
    @synchronized (self) { [GTMultitaskContainers addObject:container]; }
}
+ (void)unregisterMultitaskContainerWithContainer:(NSString *)container {
    if (!container.length) return;
    @synchronized (self) { [GTMultitaskContainers removeObject:container]; }
}
+ (BOOL)isMultitasking {
    @synchronized (self) { return GTMultitaskContainers.count > 0; }
}
+ (BOOL)isUsingContainer:(NSString *)container {
    if (!container.length) return NO;
    @synchronized (self) { return [GTMultitaskContainers containsObject:container]; }
}
@end
