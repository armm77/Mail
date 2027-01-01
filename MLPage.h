// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLMessage.h"

@class MLPage;
@protocol MLPageOwner
- (void)page:(MLPage *)page opens:(NSString *)address;
// The address under the mouse, or an empty string.
- (void)page:(MLPage *)page points:(NSString *)address;
// It cannot draw any more: the words are left.
- (void)pageEnded:(MLPage *)page;
@end

// Where a message written as a page is seen. A program apart draws it (see Engine): what is wrong in a message
// can only harm that one, that knows nothing and may do nothing.
@interface MLPage : NSView
+ (BOOL)isAvailable;
@property (weak) id<MLPageOwner> owner;
- (void)showMessage:(MLMessage *)message pictures:(BOOL)pictures;
- (void)stop;
@end

// If it asks for pictures to somebody, that would know that it was read.
BOOL MLPageHasOutside(NSString *html);
