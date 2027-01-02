#import "GTGuestRuntime.h"
#import "LiveContainer/LCSharedUtils.h"
#import "LiveContainer/LCMachOUtils.h"
#import "LiveContainer/utils.h"
#import "codesign/CodeSigner.h"

#import <UIKit/UIKit.h>
#import <crt_externs.h>
#import <dlfcn.h>
#import <mach-o/loader.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <stdlib.h>

extern NSUserDefaults *lcUserDefaults;
extern NSUserDefaults *lcSharedDefaults;
extern NSString *lcAppGroupPath;
extern NSString *lcAppUrlScheme;
extern NSBundle *lcMainBundle;
extern NSDictionary *guestAppInfo;
extern NSDictionary *guestContainerInfo;
extern BOOL isLiveProcess;

extern int LiveContainerMain(int argc, char *argv[]);

static NSString *GTGuestLastErrorKey = @"GTGuestLastError";
static NSString *GTGuestHomePathKey = @"GTGuestHomePath";

static void GTInitGUESTGlobalsIfNeeded(void) {
    if (!lcMainBundle) {
        lcMainBundle = [NSBundle mainBundle];
    }
    if (!lcUserDefaults) {
        lcUserDefaults = NSUserDefaults.standardUserDefaults;
    }
    if (!lcSharedDefaults) {
        lcSharedDefaults = [[NSUserDefaults alloc] initWithSuiteName:[LCSharedUtils appGroupID]];
    }
    if (!lcAppUrlScheme) {
        NSDictionary *info = NSBundle.mainBundle.infoDictionary;
        NSArray *types = info[@"CFBundleURLTypes"];
        if ([types isKindOfClass:NSArray.class] && types.count > 0) {
            NSDictionary *first = types.firstObject;
            NSArray *schemes = first[@"CFBundleURLSchemes"];
            if ([schemes isKindOfClass:NSArray.class] && schemes.count > 0) {
                lcAppUrlScheme = schemes.firstObject;
            }
        }
        if (!lcAppUrlScheme) {
            lcAppUrlScheme = @"gtgo";
        }
    }
    if (!lcAppGroupPath) {
        NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[LCSharedUtils appGroupID]];
        lcAppGroupPath = group.path;
    }
}

static void GTClearPendingGuestState(NSUserDefaults *ud) {
    [ud removeObjectForKey:@"selected"];
    [ud removeObjectForKey:@"selectedContainer"];
    [ud removeObjectForKey:@"launchAppUrlScheme"];
    [ud removeObjectForKey:GTGuestHomePathKey];
}

static BOOL GTSetFileProtection(NSString *path) {
    NSError *error = nil;
    BOOL ok = [[NSFileManager defaultManager] setAttributes:@{ NSFileProtectionKey: NSFileProtectionComplete }
                                              ofItemAtPath:path
                                                     error:&error];
    return ok;
}

/// 读取子应用 Mach-O 原始链接 SDK 版本；LC 默认开启 spoofSDKVersion，把 dyld 报告的 SDK
/// 还原为子应用构建时的版本，避免系统库/反篡改逻辑发现进程 SDK 异常。
static uint32_t GTGuestSDKVersionFromHeader(struct mach_header_64 *header) {
    if (!header) return 0;
    uint8_t *cursor = (uint8_t *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *command = (struct load_command *)cursor;
        if (command->cmdsize < sizeof(struct load_command)) break;
        if (command->cmd == LC_BUILD_VERSION) {
            return ((struct build_version_command *)command)->sdk;
        }
        if (command->cmd == LC_VERSION_MIN_IPHONEOS) {
            return ((struct version_min_command *)command)->sdk;
        }
        cursor += command->cmdsize;
    }
    return 0;
}

static uint32_t GTGuestSDKVersionForExecutable(NSString *execPath) {
    __block uint32_t sdkVersion = 0;
    LCParseMachO(execPath.fileSystemRepresentation, true,
        ^(const char *path, struct mach_header_64 *header, int fd, void *filePtr, uint64_t sliceSize) {
        if (header->cputype == CPU_TYPE_ARM64) {
            uint32_t version = GTGuestSDKVersionFromHeader(header);
            if (version > sdkVersion) sdkVersion = version;
        }
    });
    uint32_t minSDK = 0xb0000;
    if (sdkVersion && sdkVersion < minSDK) {
        sdkVersion = minSDK;
    }
    return sdkVersion;
}

/// iOS 26/27 对以 SDK 26+ 构建的 App 强制执行 UIScene 生命周期检查（即使声明了
/// UIDesignRequiresCompatibility）；缺少场景清单时注入最小配置 + GTGuestSceneDelegate。
/// 已安装应用每次启动前都检查，兼容曾被旧版清理逻辑移除清单的情况。
static NSString *GTEnsureSceneManifest(NSString *appPath,
                                       NSMutableDictionary *appInfo,
                                       NSDictionary *plist) {
    if (![plist[@"UIApplicationSceneManifest"] isKindOfClass:NSDictionary.class]) {
        NSString *executable = plist[@"CFBundleExecutable"];
        if (![executable isKindOfClass:NSString.class] || executable.length == 0) return nil;
        NSString *execPath = [appPath stringByAppendingPathComponent:executable];
        uint32_t builtSDK = GTGuestSDKVersionForExecutable(execPath);
        if (@available(iOS 26.0, *)) {
            if (builtSDK >= 0x1a0000) {
                NSMutableDictionary *updatedPlist = [plist mutableCopy];
                updatedPlist[@"UIApplicationSceneManifest"] = @{
                    @"UIApplicationSupportsMultipleScenes": @NO,
                    @"UISceneConfigurations": @{
                        @"UIWindowSceneSessionRoleApplication": @[
                            @{
                                @"UISceneConfigurationName": @"Default Configuration",
                                @"UISceneDelegateClassName": @"GTGuestSceneDelegate"
                            }
                        ]
                    }
                };
                NSString *infoPath = [appPath stringByAppendingPathComponent:@"Info.plist"];
                NSData *originalData = [NSData dataWithContentsOfFile:infoPath];
                NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
                if (originalData) {
                    (void)[NSPropertyListSerialization propertyListWithData:originalData
                                                                    options:0
                                                                     format:&format
                                                                      error:nil];
                }
                NSData *updatedData = [NSPropertyListSerialization dataWithPropertyList:updatedPlist
                                                                                 format:format
                                                                                options:0
                                                                                  error:nil];
                if (!updatedData || ![updatedData writeToFile:infoPath atomically:YES]) {
                    return @"无法写入子应用场景清单";
                }
                appInfo[@"GTInjectedSceneManifest"] = @YES;
            }
        }
    }
    return nil;
}

static NSString *GTPatchExecutableAndExtensions(NSString *appPath,
                                                NSMutableDictionary *appInfo,
                                                NSDictionary *plist) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *executable = plist[@"CFBundleExecutable"];
    if (![executable isKindOfClass:NSString.class] || executable.length == 0) {
        return @"Info.plist 缺少 CFBundleExecutable";
    }
    NSString *execPath = [appPath stringByAppendingPathComponent:executable];
    if (![fm fileExistsAtPath:execPath]) {
        return @"找不到子应用可执行文件";
    }

    int currentPatchRevision = 8;
    BOOL needPatch = [appInfo[@"LCPatchRevision"] intValue] < currentPatchRevision;
    if (!needPatch) {
        return nil;
    }

    // copy-delete-move to avoid kernel cached signature on the old inode
    NSString *backupPath = [NSString stringWithFormat:@"%@/%@_GTGuestPatchBackUp", appPath, executable];
    NSError *error = nil;
    if (![fm copyItemAtPath:execPath toPath:backupPath error:&error]) {
        return error.localizedDescription ?: @"无法备份子应用可执行文件";
    }
    [fm removeItemAtPath:execPath error:nil];
    if (![fm moveItemAtPath:backupPath toPath:execPath error:&error]) {
        return error.localizedDescription ?: @"无法写回子应用可执行文件";
    }

    __block BOOL hasARM64 = NO;
    __block BOOL isEncrypted = NO;
    __block BOOL segCountMismatch = NO;
    __block BOOL noSpaceForTweakLoader = NO;
    BOOL inject = ![appInfo[@"dontInjectTweakLoader"] boolValue];
    NSString *parseError = LCParseMachO(execPath.UTF8String, false,
        ^(const char *path, struct mach_header_64 *header, int fd, void *filePtr, uint64_t sliceSize) {
        if (header->cputype == CPU_TYPE_ARM64) {
            hasARM64 = YES;
            isEncrypted |= LCIsMachOEncrypted(header);
            int result = LCPatchExecSlice(path, header, sliceSize, inject);
            if (result & PATCH_EXEC_RESULT_NO_SPACE_FOR_TWEAKLOADER) noSpaceForTweakLoader = YES;
            if (result & (PATCH_EXEC_RESULT_SEG_COUNT_MISMATCH | PATCH_EXEC_RESULT_MISALIGNED_LINKEDIT_STRING_POOL)) {
                segCountMismatch = YES;
            }
        } else {
            header->filetype = MH_DYLIB;
        }
    });
    if (parseError.length) {
        return parseError;
    }
    if (isEncrypted) {
        return @"该 IPA 的可执行文件已加密，请使用解密后的安装包。";
    }
    if (!hasARM64) {
        return @"暂不支持仅含 32 位切片的子应用。";
    }
    if (noSpaceForTweakLoader) {
        appInfo[@"LCTweakLoaderCantInject"] = @YES;
        appInfo[@"dontInjectTweakLoader"] = @YES;
    }
    if (segCountMismatch) {
        appInfo[@"segCountMismatch"] = @YES;
    }

    LCPatchAppBundleFixupARM64eSlice([NSURL fileURLWithPath:appPath]);

    // Patch nested app extensions: convert executable to dylib and inject TweakLoader path.
    NSString *pluginsPath = [appPath stringByAppendingPathComponent:@"PlugIns"];
    NSArray<NSString *> *plugins = [fm contentsOfDirectoryAtPath:pluginsPath error:nil];
    for (NSString *name in plugins) {
        if (![name.pathExtension isEqualToString:@"appex"]) continue;
        NSString *bundlePath = [pluginsPath stringByAppendingPathComponent:name];
        NSDictionary *extPlist = [NSDictionary dictionaryWithContentsOfFile:
                                  [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
        NSString *extExec = extPlist[@"CFBundleExecutable"];
        if (extExec.length == 0) continue;
        NSString *path = [bundlePath stringByAppendingPathComponent:extExec];
        NSString *temporaryPath = [path stringByAppendingString:@".gtguestpatch"];
        [fm removeItemAtPath:temporaryPath error:nil];
        if (![fm copyItemAtPath:path toPath:temporaryPath error:&error]) {
            return error.localizedDescription ?: @"无法准备子应用扩展补丁";
        }
        __block BOOL extHasARM64 = NO;
        __block BOOL extEncrypted = NO;
        __block BOOL extMismatch = NO;
        NSString *extParseError = LCParseMachO(temporaryPath.fileSystemRepresentation, false,
            ^(const char *slicePath, struct mach_header_64 *header, int fd, void *filePtr, uint64_t size) {
            if (header->cputype == CPU_TYPE_ARM64) {
                extHasARM64 = YES;
                extEncrypted |= LCIsMachOEncrypted(header);
                if (!extEncrypted) {
                    int result = LCPatchExecSlice(path.fileSystemRepresentation, header, size, false);
                    if (result & (PATCH_EXEC_RESULT_SEG_COUNT_MISMATCH |
                                  PATCH_EXEC_RESULT_MISALIGNED_LINKEDIT_STRING_POOL)) {
                        extMismatch = YES;
                    }
                }
            } else {
                header->filetype = MH_DYLIB;
            }
        });
        if (!extParseError.length && (!extHasARM64 || extEncrypted)) {
            extParseError = [NSString stringWithFormat:@"%@ 需要未加密的 arm64 可执行文件", name];
        }
        if (!extParseError.length) {
            NSError *replaceError = nil;
            if (![fm replaceItemAtURL:[NSURL fileURLWithPath:path]
                        withItemAtURL:[NSURL fileURLWithPath:temporaryPath]
                       backupItemName:nil
                              options:0
                     resultingItemURL:nil
                                error:&replaceError]) {
                extParseError = replaceError.localizedDescription ?: @"扩展补丁替换失败";
            }
        }
        [fm removeItemAtPath:temporaryPath error:nil];
        if (extParseError.length) return extParseError;
        [@{ @"segCountMismatch": @(extMismatch) }
            writeToFile:[bundlePath stringByAppendingPathComponent:@"LCAppExtension.plist"]
             atomically:YES];
    }

    appInfo[@"LCPatchRevision"] = @(currentPatchRevision);
    return nil;
}

@implementation GTGuestRuntime

+ (BOOL)isLiveProcessHostContext {
    return isLiveProcess;
}

+ (void)prepareHostEnvironmentWithHomePath:(NSString *)homePath {
    if (homePath.length) {
        setenv("LC_HOME_PATH", homePath.fileSystemRepresentation, 1);
    }
    GTInitGUESTGlobalsIfNeeded();
}

+ (nullable NSString *)liveProcessBundleIdentifier {
    NSString *path = [NSBundle.mainBundle.builtInPlugInsPath stringByAppendingPathComponent:@"GTLiveProcess.appex"];
    NSBundle *bundle = [NSBundle bundleWithPath:path];
    return bundle.bundleIdentifier;
}

+ (void)setGuestCertificatePassword:(NSString *)password {
    NSUserDefaults *standard = NSUserDefaults.standardUserDefaults;
    [standard setObject:password forKey:@"LCCertificatePassword"];
    NSUserDefaults *shared = [[NSUserDefaults alloc] initWithSuiteName:[LCSharedUtils appGroupID]];
    [shared setObject:password forKey:@"LCCertificatePassword"];
}

+ (void)relaunchIntoGuestWithBundleName:(NSString *)bundleName
                     containerFolderName:(NSString *)containerFolderName
                               homePath:(NSString *)homePath
                              launchURL:(nullable NSString *)launchURL {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setObject:bundleName forKey:@"selected"];
    [ud setObject:containerFolderName forKey:@"selectedContainer"];
    [ud setObject:homePath forKey:GTGuestHomePathKey];
    if (launchURL.length) {
        [ud setObject:launchURL forKey:@"launchAppUrlScheme"];
    } else {
        [ud removeObjectForKey:@"launchAppUrlScheme"];
    }
    [ud removeObjectForKey:GTGuestLastErrorKey];
    GTInitGUESTGlobalsIfNeeded();
    [LCSharedUtils launchToGuestAppWithClassicMode:0];
}

+ (void)prepareGuestBundleAtPath:(NSString *)bundlePath
                 certificateData:(nullable NSData *)certificateData
                  privateKeyData:(nullable NSData *)privateKeyData
                        password:(nullable NSString *)password
                      completion:(void (^)(BOOL, NSString * _Nullable))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSError *readError = nil;
            NSString *infoPath = [bundlePath stringByAppendingPathComponent:@"Info.plist"];
            NSMutableDictionary *plist = [[NSDictionary dictionaryWithContentsOfFile:infoPath] mutableCopy];
            if (!plist) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, @"子应用 Info.plist 读取失败");
                });
                return;
            }
            NSString *appInfoPath = [bundlePath stringByAppendingPathComponent:@"LCAppInfo.plist"];
            NSMutableDictionary *appInfo = [[NSDictionary dictionaryWithContentsOfFile:appInfoPath] mutableCopy];
            if (!appInfo) appInfo = [NSMutableDictionary dictionary];
            appInfo[@"doSymlinkInbox"] = @NO;

            NSString *executable = plist[@"CFBundleExecutable"];
            NSString *execPath = [bundlePath stringByAppendingPathComponent:executable ?: @""];
            // 兼容选项默认值与最新 LiveContainer 一致（关闭），由 SubAppStore 显式写入；
            // 仅在用户启用「伪装 SDK 版本」且尚未计算版本时补写 SDK 值。
            if (appInfo[@"spoofSDKVersion"] == nil) {
                uint32_t sdkVersion = GTGuestSDKVersionForExecutable(execPath);
                if (sdkVersion) {
                    appInfo[@"spoofSDKVersion"] = @(sdkVersion);
                }
            }

            NSString *sceneError = GTEnsureSceneManifest(bundlePath, appInfo, plist);
            if (sceneError.length) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, sceneError);
                });
                return;
            }
            BOOL wasPatched = [appInfo[@"LCPatchRevision"] intValue] >= 8;
            NSString *patchError = GTPatchExecutableAndExtensions(bundlePath, appInfo, plist);
            if (patchError.length) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, patchError);
                });
                return;
            }
            if (![appInfo writeToFile:appInfoPath atomically:YES]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, @"无法保存 LCAppInfo.plist");
                });
                return;
            }

            NSString *currentBundleID = plist[@"CFBundleIdentifier"];
            BOOL signedBundleIDMatches = currentBundleID.length > 0 &&
                [appInfo[@"GTSignedBundleIdentifier"] isEqualToString:currentBundleID];
            if (wasPatched && signedBundleIDMatches && checkCodeSignature(execPath.UTF8String)) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(YES, nil);
                });
                return;
            }

            void (^markSigned)(void) = ^{
                if (currentBundleID.length > 0) {
                    appInfo[@"GTSignedBundleIdentifier"] = currentBundleID;
                    [appInfo writeToFile:appInfoPath atomically:YES];
                }
            };

            if (!certificateData.length) {
#if TARGET_OS_SIMULATOR
                [SecuritySigner adhocSignAppBundleAtURL:[NSURL fileURLWithPath:bundlePath]
                                       completionHandler:^(BOOL success, NSError * _Nullable error) {
                    if (success) {
                        markSigned();
                        completion(YES, nil);
                    } else {
                        completion(NO, error.localizedDescription ?: @"模拟器临时签名失败");
                    }
                }];
#else
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, @"未提供签名证书");
                });
#endif
                return;
            }
            void (^signCompletion)(BOOL, NSError * _Nullable) = ^(BOOL success, NSError * _Nullable error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!success) {
                        completion(NO, error.localizedDescription ?: @"子应用签名失败");
                    } else if (!checkCodeSignature(execPath.UTF8String)) {
                        completion(NO, @"子应用签名校验失败，请重新导入后重试。");
                    } else {
                        markSigned();
                        completion(YES, nil);
                    }
                });
            };
            if (privateKeyData.length) {
                [SecuritySigner signWithAppURL:[NSURL fileURLWithPath:bundlePath]
                               certificateData:certificateData
                                privateKeyData:privateKeyData
                             completionHandler:signCompletion];
            } else {
                NSString *pass = password ?: @"";
                [SecuritySigner signWithAppURL:[NSURL fileURLWithPath:bundlePath]
                                           key:certificateData
                                          pass:pass
                             completionHandler:signCompletion];
            }
        }
    });
}

+ (nullable NSString *)consumeLastGuestError {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSString *error = [ud stringForKey:GTGuestLastErrorKey];
    [ud removeObjectForKey:GTGuestLastErrorKey];
    if (error.length) return error;
    NSString *lcError = [ud stringForKey:@"error"];
    if (lcError.length) {
        [ud removeObjectForKey:@"error"];
        return lcError;
    }
    return nil;
}

@end

#ifndef GT_LIVE_PROCESS
__attribute__((constructor))
static void GTGuestEntryConstructor(void) {
    @autoreleasepool {
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        NSString *selected = [ud stringForKey:@"selected"];
        NSString *home = [ud stringForKey:GTGuestHomePathKey];
        if (selected.length == 0 || home.length == 0) {
            return;
        }
        setenv("LC_HOME_PATH", home.fileSystemRepresentation, 1);
        int argc = *_NSGetArgc();
        char **argv = *_NSGetArgv();
        NSLog(@"[GTGuest] booting subapp %@ from %@", selected, home);
        int result = LiveContainerMain(argc, argv);
        NSString *lcError = [ud stringForKey:@"error"];
        if (result != 0 || lcError.length) {
            if (lcError.length) {
                [ud setObject:lcError forKey:GTGuestLastErrorKey];
                [ud removeObjectForKey:@"error"];
            }
            GTClearPendingGuestState(ud);
            NSLog(@"[GTGuest] boot failed: %@", lcError ?: @(result));
        }
    }
}
#endif
