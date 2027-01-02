// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLPasswords.h"

// The panels of the master password: the one that asks for it when Mail opens, and the one that changes it.
@interface MLMasterPanel : NSObject {
    IBOutlet NSWindow *window;
    IBOutlet NSTextField *masterField, *newField, *againField, *noteText;
    IBOutlet NSButton *removeButton;
}
// NO if the person leaves it for later. If it was forgotten, those that were kept can be thrown away here.
+ (BOOL)unlock:(MLPasswords *)passwords;
// It puts one, or another, or takes it out.
+ (void)change:(MLPasswords *)passwords;
- (IBAction)ok:(id)sender;
- (IBAction)cancel:(id)sender;
- (IBAction)forget:(id)sender;
- (IBAction)removeMaster:(id)sender;
@end
