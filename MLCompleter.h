// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLAddressBook.h"

// The list that comes out under a field of addresses while a name is being written. The arrows choose, Return and Tab
// put the one that is chosen, Escape takes the list away.
@interface MLCompleter : NSObject <NSTextFieldDelegate>
- (instancetype)initWithFields:(NSArray *)fields book:(MLAddressBook *)book;
- (void)stop;
@end

// The piece between commas where the person writes; it does not exist if there is something after the cursor.
NSRange MLPieceAt(NSString *text, NSUInteger cursor);
