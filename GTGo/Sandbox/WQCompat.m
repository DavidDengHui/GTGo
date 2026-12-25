//
//  WQCompat.m
//  GTGo
//
//  Small helper shims for the WQ Files LaunchServices reader
//  (WQ Files, GPL-3.0-or-later, https://github.com/kolbicz/WQFiles).
//

#import "WQCompat.h"
#import "SandboxEscape.h"
#import "Hotdog.h"
#include <sys/stat.h>
#include <errno.h>
#include <stdarg.h>

void wq_log(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[GTAppList] %@", message);
}

BOOL wq_worse_query_available(void)
{
    return NO;
}

static BOOL wq_is_denied(int error)
{
    return error == EPERM || error == EACCES;
}

BOOL wq_stat(NSString *path, struct stat *st)
{
    if (!path.length) return NO;
    if (lstat(path.fileSystemRepresentation, st) == 0) return YES;
    if (!wq_is_denied(errno)) return NO;
    SandboxEscape *sandbox = [SandboxEscape shared];
    if ([sandbox grantAccess:path] && lstat(path.fileSystemRepresentation, st) == 0) return YES;
    if ([sandbox grantAccess:path.stringByDeletingLastPathComponent] && lstat(path.fileSystemRepresentation, st) == 0) return YES;
    return NO;
}

NSData *wq_read(NSString *path, NSUInteger maxBytes, NSString **errorText)
{
    if (!path.length) return nil;
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0 && wq_is_denied(errno)) {
        SandboxEscape *sandbox = [SandboxEscape shared];
        if ([sandbox grantAccess:path] || [sandbox grantAccess:path.stringByDeletingLastPathComponent]) {
            fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
        }
    }
    if (fd < 0) {
        if (errorText) *errorText = [NSString stringWithUTF8String:strerror(errno)];
        return nil;
    }
    NSMutableData *data = [NSMutableData data];
    uint8_t buffer[65536];
    for (;;) {
        size_t want = sizeof(buffer);
        if (maxBytes && data.length + want > maxBytes) want = maxBytes - data.length;
        if (want == 0) break;
        ssize_t n = read(fd, buffer, want);
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errorText) *errorText = [NSString stringWithUTF8String:strerror(errno)];
            close(fd);
            return nil;
        }
        if (n == 0) break;
        [data appendBytes:buffer length:(NSUInteger)n];
    }
    close(fd);
    return data;
}

NSArray<NSString *> *wq_list(NSString *dir, NSString **errorText)
{
    if (!dir.length) return nil;
    NSError *error = nil;
    NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:&error];
    if (items) return items;
    SandboxEscape *sandbox = [SandboxEscape shared];
    if ([sandbox grantAccess:dir]) {
        error = nil;
        items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:&error];
        if (items) return items;
    }
    if (!wq_worse_query_available()) {
        NSArray<NSString *> *full = wq_hotdog_list_dir(dir);
        if (full) {
            NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:full.count];
            for (NSString *path in full) {
                NSString *name = path.lastPathComponent;
                if (name.length) [names addObject:name];
            }
            return names;
        }
    }
    if (errorText) *errorText = error.localizedDescription ?: @"无法读取目录";
    return nil;
}

NSArray<NSString *> *wq_enumerate(NSString *dir, int64_t maxInode, id cancellation,
                                  void (^progress)(int64_t, int64_t, NSUInteger))
{
    (void)maxInode;
    (void)cancellation;
    NSArray<NSString *> *names = wq_list(dir, NULL);
    if (!names) return nil;
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) {
        if (!name.length) continue;
        [paths addObject:[dir stringByAppendingPathComponent:name]];
    }
    if (progress) progress(paths.count, paths.count, 0);
    return paths;
}
