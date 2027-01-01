// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLServer.h"

// The panel where the signature of each account is written.
@interface MLSignaturePanel : NSObject {
    IBOutlet NSWindow *window;
    IBOutlet NSPopUpButton *accountPopUp;
    IBOutlet NSTextView *textView;
    IBOutlet NSTextField *noteText;
}
// It leaves them in the accounts. NO if the person cancels.
+ (BOOL)changeSignaturesOf:(NSArray *)accounts first:(MLAccount *)account;
- (IBAction)chooseAccount:(id)sender;
- (IBAction)ok:(id)sender;
- (IBAction)cancel:(id)sender;
@end
