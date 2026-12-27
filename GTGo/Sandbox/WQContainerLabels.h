#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Container path -> bundle/group identifier, ported from WQ Files'
/// wq_container_label (WQAccess.m, GPL-3.0-or-later).
NSString *_Nullable wq_container_label(NSString *dir);

/// Display name: LaunchServices database, then LSApplicationProxy localizedName.
NSString *_Nullable wq_container_display_name(NSString *bundleID);

/// Rounded app icon for a bundle id, or nil if unavailable.
UIImage *_Nullable wq_container_app_icon(NSString *bundleID);

/// All known container paths and identifiers from the container manager query.
NSDictionary<NSString *, NSString *> *_Nonnull wq_container_manager_labels(void);

/// Invalidate cached label maps (after a refresh).
void wq_container_labels_invalidate(void);

NS_ASSUME_NONNULL_END
