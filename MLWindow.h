// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLServer.h"
#import "MLDraft.h"

@class MLWindow;
@protocol MLWindowOwner
// YES if it can be tried again.
- (BOOL)windowAsksPassword:(MLServer *)server saying:(NSString *)why;
- (void)windowTrusts:(MLServer *)server print:(NSString *)print;
// They were read, and which one is which is known.
- (void)windowKnowsMailboxesOf:(MLServer *)server;
// The passwords that are kept. NO if they stay closed.
- (BOOL)windowUnlocks;
// In a window of its own.
- (void)windowWrites:(MLDraft *)draft from:(MLServer *)server;
- (NSArray *)addresses;
// The mailboxes, or how many messages of them are not read, could have changed.
- (void)windowCounts;
- (void)windowReceives;
@end

// The window of the mail: the mailboxes of all the accounts, the messages of one and the one that is read.
@interface MLWindow : NSObject <MLServerDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate, NSWindowDelegate> {
    IBOutlet NSWindow *window;
    IBOutlet NSTableView *boxTable, *messageTable;
    IBOutlet NSSplitView *splitView, *rightSplitView;
    IBOutlet NSTextView *textView;
    IBOutlet NSTextField *fromText, *subjectText, *toText, *dateText, *searchField, *statusText;
    IBOutlet NSPopUpButton *partPopUp, *picturesPopUp;
    IBOutlet NSButton *saveButton, *junkButton;
    IBOutlet NSView *headerView;
}
@property (weak) id<MLWindowOwner> owner;
// That of the mailbox that is chosen.
@property (readonly) MLServer *server;
- (void)show;
- (void)setServers:(NSArray *)servers;
- (void)rulesChanged;
- (void)picturesChanged;
// Something was sent: what is in Sent may be another.
- (void)sentBy:(MLServer *)server;
// Of who wrote the message that is read, or nil.
@property (readonly) NSString *address;
- (IBAction)checkMail:(id)sender;
- (IBAction)writeMessage:(id)sender;
- (IBAction)reply:(id)sender;
- (IBAction)replyToAll:(id)sender;
- (IBAction)forward:(id)sender;
- (IBAction)previousMessage:(id)sender;
- (IBAction)nextMessage:(id)sender;
// Of the messages that are chosen, one or many.
- (IBAction)deleteMessages:(id)sender;
// That of the account of the mailbox that is chosen.
- (IBAction)emptyTrash:(id)sender;
- (IBAction)moveMessages:(id)sender;
- (IBAction)toggleJunk:(id)sender;
- (IBAction)markRead:(id)sender;
- (IBAction)markUnread:(id)sender;
- (IBAction)toggleFlag:(id)sender;
// The rules of the account, to the messages that are chosen.
- (IBAction)applyRules:(id)sender;
- (IBAction)savePart:(id)sender;
- (IBAction)search:(id)sender;
- (IBAction)findMail:(id)sender;
// Those that answer one another, together or each one where it goes.
- (IBAction)toggleConversations:(id)sender;
- (IBAction)toggleHeaders:(id)sender;
- (IBAction)toggleSource:(id)sender;
- (IBAction)togglePlain:(id)sender;
// Those that the message asks for to somebody.
- (IBAction)showPictures:(id)sender;
// Of the domain of who wrote it, from now on or not any more.
- (IBAction)toggleDomainPictures:(id)sender;
- (IBAction)showDomainPictures:(id)sender;
- (IBAction)showAllPictures:(id)sender;
@end
