#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface MultitaskManager : NSObject
+ (void)registerMultitaskContainerWithContainer:(NSString *)container;
+ (void)unregisterMultitaskContainerWithContainer:(NSString *)container;
+ (BOOL)isMultitasking;
+ (BOOL)isUsingContainer:(NSString *)container;
@end
NS_ASSUME_NONNULL_END
