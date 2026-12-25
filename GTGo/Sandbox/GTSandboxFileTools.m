//
//  GTSandboxFileTools.m
//  GTGo
//
//  Directory measurement derived from WQ Files' getattrlistbulk walker
//  (WQ Files, GPL-3.0-or-later, https://github.com/kolbicz/WQFiles).
//

#import "GTSandboxFileTools.h"
#import "SandboxEscape.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <unistd.h>

static unsigned long long gt_allocated_bytes(const struct stat *st)
{
    if (!st) return 0;
    off_t blocks = st->st_blocks;
    if (blocks <= 0) return 0;
    return (unsigned long long)blocks * 512ull;
}

static BOOL gt_denied(int error)
{
    return error == EPERM || error == EACCES;
}

static int gt_open_directory(NSString *path)
{
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) return fd;
    if (!gt_denied(errno)) return -1;
    SandboxEscape *sandbox = [SandboxEscape shared];
    if (![sandbox grantAccess:path]) return -1;
    return open(path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

enum { GT_OBJECT_NONE = 0, GT_OBJECT_REGULAR = 1, GT_OBJECT_DIRECTORY = 2 };

static void gt_scan_with_stat(int fd, NSString *path,
                              unsigned long long *total,
                              NSMutableArray<NSString *> *pending,
                              BOOL *complete)
{
    DIR *stream = fdopendir(fd);
    if (!stream) {
        close(fd);
        *complete = NO;
        return;
    }
    rewinddir(stream);
    struct dirent *entry;
    while ((entry = readdir(stream))) {
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
        struct stat st;
        if (fstatat(dirfd(stream), entry->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0) {
            if (errno != ENOENT) *complete = NO;
            continue;
        }
        if (S_ISREG(st.st_mode)) {
            *total += gt_allocated_bytes(&st);
        } else if (S_ISDIR(st.st_mode)) {
            NSString *name = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:entry->d_name
                                                                                         length:strlen(entry->d_name)];
            if (name.length) [pending addObject:[path stringByAppendingPathComponent:name]];
        }
    }
    closedir(stream);
}

unsigned long long gt_measure_directory(NSString *root, BOOL *completeOut)
{
    if (!root.length) return 0;
    BOOL complete = YES;
    unsigned long long total = 0;
    NSMutableArray<NSString *> *stack = [NSMutableArray arrayWithObject:root];
    NSMutableData *scratch = [NSMutableData dataWithLength:128 * 1024];
    struct attrlist wanted = {0};
    wanted.bitmapcount = ATTR_BIT_MAP_COUNT;
    wanted.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_OBJTYPE;
    wanted.fileattr = ATTR_FILE_ALLOCSIZE;

    while (stack.count > 0) {
        @autoreleasepool {
            NSString *path = stack.lastObject;
            [stack removeLastObject];
            int fd = gt_open_directory(path);
            if (fd < 0) {
                if (errno != ENOENT && errno != ENOTDIR) complete = NO;
                continue;
            }
            BOOL bulkOK = YES;
            unsigned long long bulkTotal = 0;
            NSMutableArray<NSString *> *bulkFolders = [NSMutableArray array];
            char *buffer = scratch.mutableBytes;
            const size_t bufferSize = scratch.length;
            for (;;) {
                int count = getattrlistbulk(fd, &wanted, buffer, bufferSize, 0);
                if (count == 0) break;
                if (count < 0) {
                    if (errno == EINTR) continue;
                    bulkOK = NO;
                    break;
                }
                char *entry = buffer;
                for (int i = 0; i < count; i++) {
                    char *field = entry;
                    uint32_t length = 0;
                    memcpy(&length, field, sizeof(length));
                    if (length < sizeof(uint32_t)) { bulkOK = NO; break; }
                    field += sizeof(uint32_t);
                    attribute_set_t returned;
                    memcpy(&returned, field, sizeof(returned));
                    field += sizeof(attribute_set_t);
                    uint32_t entryError = 0;
                    if (returned.commonattr & ATTR_CMN_ERROR) {
                        memcpy(&entryError, field, sizeof(entryError));
                        field += sizeof(uint32_t);
                    }
                    const char *name = NULL;
                    if (returned.commonattr & ATTR_CMN_NAME) {
                        attrreference_t reference;
                        memcpy(&reference, field, sizeof(reference));
                        name = field + reference.attr_dataoffset;
                        field += sizeof(attrreference_t);
                    }
                    fsobj_type_t type = GT_OBJECT_NONE;
                    BOOL typed = (returned.commonattr & ATTR_CMN_OBJTYPE) != 0;
                    if (typed) {
                        memcpy(&type, field, sizeof(type));
                        field += sizeof(fsobj_type_t);
                    }
                    entry += length;
                    if (!name || !name[0]) { if (entryError && entryError != ENOENT) complete = NO; continue; }
                    if (!strcmp(name, ".") || !strcmp(name, "..")) continue;
                    BOOL sized = (returned.fileattr & ATTR_FILE_ALLOCSIZE) != 0;
                    if (entryError || !typed || (type == GT_OBJECT_REGULAR && !sized)) {
                        struct stat st;
                        if (fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0) {
                            if (S_ISREG(st.st_mode)) bulkTotal += gt_allocated_bytes(&st);
                            else if (S_ISDIR(st.st_mode)) {
                                NSString *child = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:name length:strlen(name)];
                                if (child.length) [bulkFolders addObject:[path stringByAppendingPathComponent:child]];
                            }
                        } else if (errno != ENOENT) {
                            complete = NO;
                        }
                        continue;
                    }
                    if (type == GT_OBJECT_REGULAR) {
                        off_t size = 0;
                        memcpy(&size, field, sizeof(size));
                        if (size > 0) bulkTotal += (unsigned long long)size;
                    } else if (type == GT_OBJECT_DIRECTORY) {
                        NSString *child = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:name length:strlen(name)];
                        if (child.length) [bulkFolders addObject:[path stringByAppendingPathComponent:child]];
                    }
                }
                if (!bulkOK) break;
            }
            if (bulkOK) {
                total += bulkTotal;
                [stack addObjectsFromArray:bulkFolders];
                close(fd);
            } else {
                if (lseek(fd, 0, SEEK_SET) < 0) {
                    close(fd);
                    complete = NO;
                    continue;
                }
                gt_scan_with_stat(fd, path, &total, stack, &complete);
            }
        }
    }
    if (completeOut) *completeOut = complete;
    return total;
}

static unsigned long long gt_purge_children(NSString *dir, BOOL *complete)
{
    unsigned long long freed = 0;
    DIR *stream = opendir(dir.fileSystemRepresentation);
    if (!stream) {
        if (errno == ENOENT || errno == ENOTDIR) return 0;
        SandboxEscape *sandbox = [SandboxEscape shared];
        if ([sandbox grantAccess:dir]) {
            stream = opendir(dir.fileSystemRepresentation);
        }
        if (!stream) {
            *complete = NO;
            return 0;
        }
    }
    struct dirent *entry;
    while ((entry = readdir(stream))) {
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
        NSString *name = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:entry->d_name
                                                                                     length:strlen(entry->d_name)];
        if (!name.length) continue;
        NSString *child = [dir stringByAppendingPathComponent:name];
        struct stat st;
        if (lstat(child.fileSystemRepresentation, &st) != 0) {
            if (errno != ENOENT) *complete = NO;
            continue;
        }
        if (S_ISDIR(st.st_mode)) {
            freed += gt_purge_children(child, complete);
            if (rmdir(child.fileSystemRepresentation) == 0) {
                freed += gt_allocated_bytes(&st);
            } else if (errno == EACCES || errno == EPERM) {
                if ([[SandboxEscape shared] grantAccess:child] && rmdir(child.fileSystemRepresentation) == 0) {
                    freed += gt_allocated_bytes(&st);
                } else {
                    *complete = NO;
                }
            } else if (errno != ENOENT) {
                *complete = NO;
            }
        } else {
            if (unlink(child.fileSystemRepresentation) == 0) {
                freed += gt_allocated_bytes(&st);
            } else if (errno == EACCES || errno == EPERM) {
                if ([[SandboxEscape shared] grantAccess:child] && unlink(child.fileSystemRepresentation) == 0) {
                    freed += gt_allocated_bytes(&st);
                } else {
                    *complete = NO;
                }
            } else if (errno != ENOENT) {
                *complete = NO;
            }
        }
    }
    closedir(stream);
    return freed;
}

unsigned long long gt_purge_directory(NSString *path, BOOL *completeOut)
{
    if (!path.length) return 0;
    BOOL complete = YES;
    [[SandboxEscape shared] grantAccess:path];
    unsigned long long freed = gt_purge_children(path, &complete);
    if (completeOut) *completeOut = complete;
    return freed;
}
