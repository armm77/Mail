// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLStore.h"

// The panel that asks where the messages go.
@interface MLMovePanel : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
    IBOutlet NSWindow *window;
    IBOutlet NSTableView *boxTable;
    IBOutlet NSTextField *noteText;
    IBOutlet NSButton *moveButton;
}
// The path of the one that is chosen, or nil.
+ (NSString *)chooseFrom:(NSArray *)mailboxes saying:(NSString *)what;
- (IBAction)move:(id)sender;
- (IBAction)cancel:(id)sender;
@end

// As the person sees it: those that are inside another go to the right.
NSString *MLTitleOfMailbox(MLMailbox *box);
// If messages of the mailbox at that path can be left in it.
BOOL MLMailboxTakes(MLMailbox *box, NSString *path);
