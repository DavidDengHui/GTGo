//
//  GTSandboxFileTools.h
//  GTGo
//
//  Fast directory measurement and content purge for sandbox-granted app containers.
//  Measurement uses getattrlistbulk like WQ Files (GPL-3.0-or-later).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Recursively sums allocated bytes below `path` (symlinks are not followed).
/// Returns 0 for a missing folder; `complete` becomes NO when any folder cannot be opened.
unsigned long long gt_measure_directory(NSString *path, BOOL * _Nullable complete);

/// Removes every child inside `path` without removing `path` itself.
/// Returns the allocated bytes of removed items; `complete` becomes NO if any removal failed.
unsigned long long gt_purge_directory(NSString *path, BOOL * _Nullable complete);

NS_ASSUME_NONNULL_END
