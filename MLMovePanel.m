// SPDX-License-Identifier: BSD-2-Clause
#import "MLMovePanel.h"
#import "MLText.h"

NSString *MLTitleOfMailbox(MLMailbox *box) {
    NSDictionary *names = @{ @"inbox" : @"Inbox", @"drafts" : @"Drafts", @"sent" : @"Sent", @"trash" : @"Trash", @"junk" : @"Junk", @"archive" : @"Archive", @"all" : @"All Mail", @"flagged" : @"Flagged" };
    if (names[box.use ?: @""]) return names[box.use];
    NSArray *parts = [box.delimiter length] ? [box.path componentsSeparatedByString:box.delimiter] : @[ box.path ];
    return [[@"" stringByPaddingToLength:3 * ([parts count] - 1) withString:@" " startingAtIndex:0] stringByAppendingString:MLMailboxName([parts lastObject])];
}

// That of the flagged ones is not a place: the server fills it.
BOOL MLMailboxTakes(MLMailbox *box, NSString *path) { return box.canOpen && ![box.use isEqualToString:@"flagged"] && ![box.path isEqualToString:path]; }

@implementation MLMovePanel {
    NSArray *_boxes;
}

// The last one, for the next time.
static NSString *Last;

+ (NSString *)chooseFrom:(NSArray *)mailboxes saying:(NSString *)what {
    MLMovePanel *panel = [self new];
    panel->_boxes = mailboxes;
    if (![mailboxes count] || ![NSBundle loadNibNamed:@"MovePanel" owner:panel]) return nil;
    return [panel _ask:what];
}

- (NSString *)_ask:(NSString *)what {
    [window setReleasedWhenClosed:NO];
    [noteText setStringValue:what];
    [boxTable setDoubleAction:@selector(move:)], [boxTable setTarget:self];
    [boxTable reloadData];
    NSUInteger last = Last ? [[_boxes valueForKey:@"path"] indexOfObject:Last] : NSNotFound;
    if (last != NSNotFound) [boxTable selectRowIndexes:[NSIndexSet indexSetWithIndex:last] byExtendingSelection:NO], [boxTable scrollRowToVisible:last];
    [self tableViewSelectionDidChange:nil];
    [window center];
    [window makeFirstResponder:boxTable];
    NSInteger answer = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    NSInteger i = [boxTable selectedRow];
    [boxTable setDataSource:nil], [boxTable setDelegate:nil];
    if (answer != NSRunStoppedResponse || i < 0) return nil;
    return Last = [[_boxes[i] path] copy];
}

- (void)move:(id)sender {
    // The double click may be over the header.
    if ([boxTable selectedRow] < 0 || (sender == boxTable && [boxTable clickedRow] < 0)) { NSBeep(); return; }
    [NSApp stopModal];
}
- (void)cancel:(id)sender { [NSApp abortModal]; }

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [_boxes count]; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)i { return MLTitleOfMailbox(_boxes[i]); }
- (void)tableViewSelectionDidChange:(NSNotification *)notification { [moveButton setEnabled:[boxTable selectedRow] >= 0]; }
@end
