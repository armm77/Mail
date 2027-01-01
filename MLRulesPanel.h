// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLServer.h"

// The panel where the rules of each account are written.
@interface MLRulesPanel : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
    IBOutlet NSWindow *window;
    IBOutlet NSPopUpButton *accountPopUp, *wherePopUp, *howPopUp, *mailboxPopUp;
    IBOutlet NSTableView *ruleTable;
    IBOutlet NSTextField *wordsField;
    IBOutlet NSButton *readButton, *flagButton, *removeButton, *upButton, *downButton;
}
// It leaves them in the accounts. address: what a new rule looks for at first. NO if the person cancels.
+ (BOOL)changeRulesOf:(NSArray *)servers first:(MLServer *)server from:(NSString *)address;
- (IBAction)chooseAccount:(id)sender;
- (IBAction)addRule:(id)sender;
- (IBAction)removeRule:(id)sender;
- (IBAction)moveUp:(id)sender;
- (IBAction)moveDown:(id)sender;
// Any of the controls of the rule that is chosen.
- (IBAction)changeRule:(id)sender;
- (IBAction)ok:(id)sender;
- (IBAction)cancel:(id)sender;
@end
