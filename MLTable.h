// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>

// The list of messages. That of AppKit asks to choose a row first and to drag it after; here it is all in one go.
@interface MLTable : NSTableView
@end

// What the delegate of the table can have: to open or close what a row has under it. With a point, if that is where it is
// done, and then to the contrary of what it was. It says if it did.
@interface NSObject (MLTableTurns)
- (BOOL)table:(NSTableView *)table turnsRow:(NSInteger)row open:(BOOL)open at:(NSPoint)p;
@end
