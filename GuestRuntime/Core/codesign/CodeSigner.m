//
//  CodeSigner.m
//  codesign
//
//  Created by samsam on 1/15/26.
//

#import "CodeSigner.h"
#import <Security/Security.h>
#import "SecCodeSigner.h"
#import "SecStaticCode.h"
#import <libkern/OSByteOrder.h>
#import <mach-o/fat.h>
#import <mach-o/loader.h>
#import <errno.h>
#import <stdio.h>
#import "AppleCerts.h"
#import "../LiveContainer/LCMachOUtils.h"

CFArrayRef SecCertificateCopyOrganizationalUnit(SecCertificateRef certificate);
CFAbsoluteTime SecCertificateNotValidAfter(SecCertificateRef certificate);

static NSError *securityError(OSStatus status, NSString *operation) {
    NSString *message = CFBridgingRelease(SecCopyErrorMessageString(status, NULL));
    NSString *description = [NSString stringWithFormat:@"%@ (%@)", operation, message ?: @(status)];
    return [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey: description}];
}

static bool appleG3Installed = false;
static void installAppleDevelopmentIntermediate(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        id intermediate;
        
        CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, Apple_Worldwide_Developer_Relations_Certification_Authority_G3, sizeof(Apple_Worldwide_Developer_Relations_Certification_Authority_G3), kCFAllocatorNull);

        intermediate = CFBridgingRelease(SecCertificateCreateWithData(NULL, data));
        CFRetain(data);
        if (intermediate) {
            NSDictionary *query = @{
                (__bridge id)kSecClass: (__bridge id)kSecClassCertificate,
                (__bridge id)kSecValueRef: intermediate
            };
            OSStatus status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
            if (status != errSecSuccess && status != errSecDuplicateItem) {
                NSLog(@"[LC] %@", securityError(status, @"Could not import the Apple development intermediate"));
            }
        }
        appleG3Installed = true;
    });
}

static BOOL GTReadDERLength(const uint8_t *bytes, NSUInteger len, NSUInteger *pos, NSUInteger *outLen) {
    if (*pos >= len) return NO;
    uint8_t first = bytes[*pos];
    *pos += 1;
    if ((first & 0x80) == 0) {
        *outLen = first;
        return YES;
    }
    NSUInteger count = first & 0x7F;
    if (count == 0 || count > 4 || *pos + count > len) return NO;
    NSUInteger value = 0;
    for (NSUInteger i = 0; i < count; i++) value = (value << 8) | bytes[*pos + i];
    *pos += count;
    *outLen = value;
    return YES;
}

/// SecKeyCreateWithData 需要 PKCS#1 RSAPrivateKey DER；若传入 PKCS#8 PrivateKeyInfo 则取出内部 OCTET STRING。
static NSData *GTNormalizeRSAPrivateKeyDER(NSData *der) {
    const uint8_t *bytes = der.bytes;
    NSUInteger len = der.length;
    if (len < 8 || bytes[0] != 0x30) return der;
    NSUInteger pos = 1, contentLen = 0;
    if (!GTReadDERLength(bytes, len, &pos, &contentLen)) return der;
    NSUInteger end = pos + contentLen;
    if (end > len) return der;
    // INTEGER version
    if (pos >= end || bytes[pos] != 0x02) return der;
    NSUInteger p = pos + 1, l = 0;
    if (!GTReadDERLength(bytes, end, &p, &l)) return der;
    p += l;
    // AlgorithmIdentifier SEQUENCE
    if (p >= end || bytes[p] != 0x30) return der;
    p += 1;
    if (!GTReadDERLength(bytes, end, &p, &l)) return der;
    p += l;
    // OCTET STRING 内部为 PKCS#1
    if (p >= end || bytes[p] != 0x04) return der;
    p += 1;
    if (!GTReadDERLength(bytes, end, &p, &l)) return der;
    if (p + l > end) return der;
    return [der subdataWithRange:NSMakeRange(p, l)];
}

static SecIdentityRef copyKeyPairIdentity(NSData *certificateData, NSData *privateKeyData, NSError **error) CF_RETURNS_RETAINED {
    if (!certificateData.length) {
        if (error) *error = securityError(errSecParam, @"Missing certificate data");
        return NULL;
    }
    if (!privateKeyData.length) {
        if (error) *error = securityError(errSecParam, @"Missing private key data");
        return NULL;
    }
    SecCertificateRef cert = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)certificateData);
    if (!cert) {
        if (error) *error = securityError(errSecDecode, @"Could not parse the signing certificate");
        return NULL;
    }
    NSData *rsaDER = GTNormalizeRSAPrivateKeyDER(privateKeyData);
    NSDictionary *attrs = @{
        (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeRSA,
        (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPrivate
    };
    CFErrorRef cfError = NULL;
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)rsaDER, (__bridge CFDictionaryRef)attrs, &cfError);
    if (!key) {
        if (error) *error = CFBridgingRelease(cfError) ?: securityError(errSecDecode, @"Could not parse the signing private key");
        CFRelease(cert);
        return NULL;
    }
    SecIdentityRef identity = SecIdentityCreate(NULL, cert, key);
    CFRelease(cert);
    CFRelease(key);
    if (!identity) {
        if (error) *error = securityError(errSecDecode, @"Could not create the signing identity");
    }
    return identity;
}

static SecIdentityRef copyPKCS12Identity(NSData *data, NSString *password, NSError **error) CF_RETURNS_RETAINED {
    if (!data.length) {
        if (error) *error = securityError(errSecParam, @"Missing PKCS#12 data");
        return NULL;
    }

    NSDictionary *options = @{ (__bridge id)kSecImportExportPassphrase: password ?: @"" };
    CFArrayRef items = NULL;
    OSStatus status = SecPKCS12Import((__bridge CFDataRef)data, (__bridge CFDictionaryRef)options, &items);
    if (status != errSecSuccess || !items || CFArrayGetCount(items) == 0) {
        if (items) CFRelease(items);
        if (error) *error = securityError(status, @"Could not parse the PKCS#12 signing identity");
        return NULL;
    }
    NSDictionary *item = (__bridge NSDictionary *)CFArrayGetValueAtIndex(items, 0);
    id identity = item[(__bridge id)kSecImportItemIdentity];
    SecIdentityRef result = NULL;
    if (identity) {
        result = (SecIdentityRef)CFRetain((__bridge CFTypeRef)identity);
    }
    CFRelease(items);
    if (!result && error) *error = securityError(errSecDecode, @"Could not find a signing identity in the PKCS#12 data");
    return result;
}

static BOOL isMachOExecutable(NSURL *url) {
    FILE *file = fopen(url.fileSystemRepresentation, "rb");
    if (!file) return NO;
    
    struct mach_header_64 header;
    size_t len = fread(&header, 1, sizeof(header), file);
    fclose(file);
    
    if (len >= sizeof(uint32_t) && header.magic == FAT_CIGAM) {
        return true;
    }
    // thin 64-bit Mach-O for the CPU only: GPU binaries such as Metal archives (cputype applegpu, 0x01000013) are data, not code, and have no room for a code signature
    return len == sizeof(header) && header.magic == MH_MAGIC_64 && header.cputype == CPU_TYPE_ARM64;

}

static NSArray<NSURL *> *nestedMachOFiles(NSURL *bundleURL, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    __block NSError *enumerationError;
    NSDirectoryEnumerator<NSURL *> *enumerator = [fm enumeratorAtURL:bundleURL
                                        includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                                                           options:NSDirectoryEnumerationSkipsHiddenFiles
                                                      errorHandler:^BOOL(__unused NSURL *url, NSError *directoryError) {
        enumerationError = directoryError;
        return NO;
    }];
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *url in enumerator) {
        NSNumber *isRegularFile;
        if (![url getResourceValue:&isRegularFile forKey:NSURLIsRegularFileKey error:error]) return nil;
        if (isRegularFile.boolValue && isMachOExecutable(url)) [files addObject:url];
    }
    if (enumerationError) {
        *error = enumerationError;
        return nil;
    }

    [files sortUsingComparator:^NSComparisonResult(NSURL *left, NSURL *right) {
        NSComparisonResult depthOrder = [@(right.pathComponents.count) compare:@(left.pathComponents.count)];
        return depthOrder == NSOrderedSame ? [left.path compare:right.path] : depthOrder;
    }];
    return files;
}

static NSError *applySignature(NSURL *url, NSDictionary *parameters) {
    SecCodeSignerRef signer = NULL;
    OSStatus status = SecCodeSignerCreate((__bridge CFDictionaryRef)parameters, kSecCSDefaultFlags, &signer);
    if (status != errSecSuccess) return securityError(status, @"Could not create the code signer");

    SecStaticCodeRef code = NULL;
    status = SecStaticCodeCreateWithPathAndAttributes((__bridge CFURLRef)url, kSecCSDefaultFlags, (__bridge CFDictionaryRef)@{}, &code);
    if (status != errSecSuccess) {
        CFRelease(signer);
        return securityError(status, @"Could not open the executable for signing");
    }

    CFErrorRef signingError = NULL;
    status = SecCodeSignerAddSignatureWithErrors(signer, code, kSecCSDefaultFlags, &signingError);
    if(status == errSecInternalComponent && !appleG3Installed) {
        installAppleDevelopmentIntermediate();
        signingError = NULL;
        status = SecCodeSignerAddSignatureWithErrors(signer, code, kSecCSDefaultFlags, &signingError);
    }
    NSError *error = CFBridgingRelease(signingError);
    CFRelease(code);
    CFRelease(signer);
    return status == errSecSuccess ? nil : (error ?: securityError(status, @"Could not sign the executable"));
}

static NSError *signFile(NSURL *url, NSDictionary *parameters) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *directory = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:
                        [@".lc-sign-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *error;
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:&error]) return error;

    // Replace the original with a newly signed inode so the kernel discards its cached signature.
    NSURL *copy = [directory URLByAppendingPathComponent:url.lastPathComponent isDirectory:NO];
    if ([fm copyItemAtURL:url toURL:copy error:&error]) {
        error = applySignature(copy, parameters);
        if (!error && rename(copy.fileSystemRepresentation, url.fileSystemRepresentation) != 0) {
            error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        }
    }
    [fm removeItemAtURL:directory error:nil];
    return error;
}

static void fixMachO(NSURL *file) {
    LCParseMachO(file.fileSystemRepresentation, NO, ^(const char *path, struct mach_header_64 *header, int fd, void *filePtr, uint64_t sliceSize) {
        
        struct load_command *command;
        if(header->magic == MH_MAGIC) {
            command = (struct load_command *)((uint8_t*)header + sizeof(struct mach_header));
        } else {
            command = (struct load_command *)((uint8_t*)header + sizeof(struct mach_header_64));
        }
        
        for(int i = 0; i < header->ncmds; i++) {
            if (command->cmd == LC_CODE_SIGNATURE) {
                // fix #1794, malformed mach-o file, LC_CODE_SIGNATURE does not point to end of file
                // https://github.com/apple-oss-distributions/Security/blob/db15acbe6a7f257a859ad9a3bb86097bfe0679d9/OSX/include/security_codesigning/codesign_alloc.cpp#L244
                struct linkedit_data_command* csCmd = (struct linkedit_data_command* )command;
                if(csCmd->dataoff + csCmd->datasize < sliceSize - 7 || csCmd->dataoff + csCmd->datasize > sliceSize) {
                    csCmd->datasize = (uint32_t)sliceSize - csCmd->dataoff;
                }
                
            }
            
            command = (struct load_command *)((void *)command + command->cmdsize);
        }
    });
}

static NSString *appBundleIdentifierForURL(NSURL *appURL) {
    NSString *infoPath = [appURL.path stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    NSString *identifier = plist[@"CFBundleIdentifier"];
    if ([identifier isKindOfClass:NSString.class] && identifier.length > 0) {
        return identifier;
    }
    return NSBundle.mainBundle.bundleIdentifier;
}

static void signFilesWithIdentity(NSArray<NSURL *> *files, SecIdentityRef identity, NSString *bundleIdentifier,
                                  NSProgress *progress, void (^completion)(BOOL, NSError *)) {
    NSDictionary *parameters = @{
        (__bridge id)kSecCodeSignerIdentity: CFBridgingRelease(identity),
        (__bridge id)kSecCodeSignerIdentifier: bundleIdentifier.length ? bundleIdentifier : (NSBundle.mainBundle.bundleIdentifier ?: @"")
    };
    progress.totalUnitCount = files.count;
    NSMutableArray<NSString *> *failures = [NSMutableArray array];
    for (NSURL *url in files) {
        @autoreleasepool {
            fixMachO(url);
            NSError *fileError = signFile(url, parameters);
            if (fileError) {
                [failures addObject:[NSString stringWithFormat:@"%@: %@", url.path, fileError.localizedDescription]];
            }
            progress.completedUnitCount++;
        }
    }

    if (failures.count) {
        completion(NO, [NSError errorWithDomain:NSOSStatusErrorDomain code:errSecCSUnsigned
                                        userInfo:@{NSLocalizedDescriptionKey: [failures componentsJoinedByString:@"\n"]}]);
    } else {
        completion(YES, nil);
    }
}

static void signFiles(NSArray<NSURL *> *files, NSData *data, NSString *password, NSString *bundleIdentifier,
                      NSProgress *progress, void (^completion)(BOOL, NSError *)) {
    NSError *error;
    SecIdentityRef identity = copyPKCS12Identity(data, password, &error);
    if (!identity) {
        completion(NO, error);
        return;
    }
    signFilesWithIdentity(files, identity, bundleIdentifier, progress, completion);
}

@implementation SecuritySigner

+ (NSProgress *)signWithAppURL:(NSURL *)appURL key:(NSData *)key pass:(NSString *)pass completionHandler:(void (^)(BOOL, NSError *))completionHandler {
    NSProgress *progress = [NSProgress progressWithTotalUnitCount:1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error;
        NSArray<NSURL *> *files = nestedMachOFiles(appURL, &error);
        if (!files.count) {
            completionHandler(NO, error ?: securityError(errSecCSNoMainExecutable, @"No Mach-O executables found"));
            return;
        }
        signFiles(files, key, pass, appBundleIdentifierForURL(appURL), progress, completionHandler);
    });
    return progress;
}

+ (NSProgress *)signWithAppURL:(NSURL *)appURL certificateData:(NSData *)certificateData privateKeyData:(NSData *)privateKeyData completionHandler:(void (^)(BOOL, NSError * _Nullable))completionHandler {
    NSProgress *progress = [NSProgress progressWithTotalUnitCount:1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<NSURL *> *files = nestedMachOFiles(appURL, &error);
        if (!files.count) {
            completionHandler(NO, error ?: securityError(errSecCSNoMainExecutable, @"No Mach-O executables found"));
            return;
        }
        SecIdentityRef identity = copyKeyPairIdentity(certificateData, privateKeyData, &error);
        if (!identity) {
            completionHandler(NO, error);
            return;
        }
        signFilesWithIdentity(files, identity, appBundleIdentifierForURL(appURL), progress, completionHandler);
    });
    return progress;
}

+ (NSProgress *)signWithFileURLs:(NSArray<NSURL *> *)fileURLs key:(NSData *)key pass:(NSString *)pass completionHandler:(void (^)(BOOL, NSError *))completionHandler {
    NSProgress *progress = [NSProgress progressWithTotalUnitCount:fileURLs.count];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        signFiles(fileURLs, key, pass, NSBundle.mainBundle.bundleIdentifier, progress, completionHandler);
    });
    return progress;
}

+ (void)adhocSignAppBundleAtURL:(NSURL *)appURL completionHandler:(void (^)(BOOL, NSError * _Nullable))completionHandler {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSArray<NSURL *> *files = nestedMachOFiles(appURL, &error);
        if (!files.count) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completionHandler(NO, error ?: securityError(errSecCSNoMainExecutable, @"No Mach-O executables found"));
            });
            return;
        }
        NSString *identifier = appBundleIdentifierForURL(appURL);
        NSDictionary *parameters = @{
            (__bridge id)kSecCodeSignerIdentifier: identifier.length ? identifier : (NSBundle.mainBundle.bundleIdentifier ?: @"com.ddh.GTGo"),
            (__bridge id)kSecCodeSignerIdentity: NSNull.null
        };
        NSMutableArray<NSString *> *failures = [NSMutableArray array];
        for (NSURL *url in files) {
            @autoreleasepool {
                fixMachO(url);
                NSError *fileError = applySignature(url, parameters);
                if (fileError) {
                    [failures addObject:[NSString stringWithFormat:@"%@: %@", url.path, fileError.localizedDescription]];
                }
            }
        }
        NSError *resultError = failures.count
            ? [NSError errorWithDomain:NSOSStatusErrorDomain code:errSecCSUnsigned
                             userInfo:@{ NSLocalizedDescriptionKey: [failures componentsJoinedByString:@"\n"] }]
            : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            completionHandler(failures.count == 0, resultError);
        });
    });
}

+ (BOOL)adhocSignMachOAtPath:(NSURL *)fileURL bundleId:(NSString *)bundleId entitlementData:(NSData *)entitlementData {
    uint32_t header[] = {OSSwapHostToBigInt32(0xFADE7171), OSSwapHostToBigInt32((uint32_t)(2 * sizeof(uint32_t) + entitlementData.length))};
    NSMutableData *blob = [NSMutableData dataWithBytes:header length:sizeof(header)];
    [blob appendData:entitlementData];

    NSError *error = applySignature(fileURL, @{
        (__bridge id)kSecCodeSignerIdentifier: bundleId ?: @"",
        (__bridge id)kSecCodeSignerIdentity: NSNull.null,
        (__bridge id)kSecCodeSignerEntitlements: blob
    });
    if (error) NSLog(@"[LC] %@", error);
    return error == nil;
}

@end

@implementation LCCertWrapper {
    id _certificate;
}

+ (instancetype)certificateWithPKCS12Data:(NSData *)data password:(NSString *)password error:(NSError **)error {
    SecIdentityRef identity = copyPKCS12Identity(data, password, error);
    if (!identity) return nil;

    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    CFRelease(identity);
    if (status != errSecSuccess) {
        if (error) *error = securityError(status, @"Could not read the signing certificate");
        return nil;
    }

    LCCertWrapper *wrapper = [self alloc];
    wrapper->_certificate = CFBridgingRelease(certificate);
    return wrapper;
}

- (NSString *)organizationalUnit {
    NSArray *units = CFBridgingRelease(SecCertificateCopyOrganizationalUnit((__bridge SecCertificateRef)_certificate));
    return [units.firstObject isKindOfClass:NSString.class] ? units.firstObject : nil;
}

- (NSDate *)notValidAfter {
    return [NSDate dateWithTimeIntervalSinceReferenceDate:SecCertificateNotValidAfter((__bridge SecCertificateRef)_certificate)];
}

- (BOOL)checkValidityWithError:(NSError **)error {
    CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, Apple_Worldwide_Developer_Relations_Certification_Authority_G3, sizeof(Apple_Worldwide_Developer_Relations_Certification_Authority_G3), kCFAllocatorNull);

    id intermediate = CFBridgingRelease(SecCertificateCreateWithData(NULL, data));
    CFRelease(data);
    
    NSArray *certificates = intermediate ? @[_certificate, intermediate] : @[_certificate];
    id basicPolicy = CFBridgingRelease(SecPolicyCreateBasicX509());
    // 1 << 5 = kSecRevocationOnlineCheck
    id revocationPolicy = CFBridgingRelease(SecPolicyCreateRevocation(kSecRevocationRequirePositiveResponse | (1 << 5)));
    NSArray *policies = @[basicPolicy, revocationPolicy];
    SecTrustRef trust = NULL;
    OSStatus status = SecTrustCreateWithCertificates((__bridge CFArrayRef)certificates, (__bridge CFArrayRef)policies, &trust);
    if (status != errSecSuccess) {
        if (error) *error = securityError(status, @"Could not create the signing certificate trust");
        return NO;
    }

    SecTrustSetNetworkFetchAllowed(trust, true);
    CFErrorRef trustError = NULL;
    BOOL valid = SecTrustEvaluateWithError(trust, &trustError);
    NSError *evaluationError = CFBridgingRelease(trustError);
    CFRelease(trust);
    if (!valid && error) *error = evaluationError;
    return valid;
}

@end
