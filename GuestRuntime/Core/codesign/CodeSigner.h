//
//  CodeSigner.h
//  codesign
//
//  Created by s s on 1/15/26.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SecuritySigner : NSObject
+ (NSProgress *)signWithAppURL:(NSURL *)appURL key:(nullable NSData *)key pass:(nullable NSString *)pass completionHandler:(void (^)(BOOL success, NSError * _Nullable error))completionHandler;
/// 直接使用证书 DER 与私钥 DER（PKCS#8 或 PKCS#1 RSA）创建 SecIdentity 并签名，避免依赖 PKCS#12 封装。
+ (NSProgress *)signWithAppURL:(NSURL *)appURL certificateData:(NSData *)certificateData privateKeyData:(NSData *)privateKeyData completionHandler:(void (^)(BOOL success, NSError * _Nullable error))completionHandler;
+ (NSProgress *)signWithFileURLs:(NSArray<NSURL *> *)fileURLs key:(nullable NSData *)key pass:(nullable NSString *)pass completionHandler:(void (^)(BOOL success, NSError * _Nullable error))completionHandler;
+ (BOOL)adhocSignMachOAtPath:(NSURL *)fileURL bundleId:(nullable NSString *)bundleId entitlementData:(NSData *)entitlementData;
+ (void)adhocSignAppBundleAtURL:(NSURL *)appURL completionHandler:(void (^)(BOOL success, NSError * _Nullable error))completionHandler;
@end

@interface LCCertWrapper : NSObject
@property(nonatomic, readonly, nullable) NSString *organizationalUnit;
@property(nonatomic, readonly) NSDate *notValidAfter;
- (instancetype)init NS_UNAVAILABLE;
+ (nullable instancetype)certificateWithPKCS12Data:(nullable NSData *)data password:(nullable NSString *)password error:(NSError **)error;
- (BOOL)checkValidityWithError:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
