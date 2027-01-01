// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLServer.h"

// The panel that asks how to get to an account.
@interface MLAccountPanel : NSObject {
    IBOutlet NSWindow *window;
    IBOutlet NSPopUpButton *providerPopUp;
    IBOutlet NSTextField *addressField, *userField, *passwordField, *hostField, *portField, *nameField, *outHostField, *outPortField, *noteText;
    IBOutlet NSButton *rememberButton, *okButton;
}
// With an account, only its password is asked for. nil if the person cancels.
+ (MLAccount *)accountFrom:(MLAccount *)account password:(NSString **)password keep:(BOOL *)keep;
// How it sends, its name and its password, that is empty if it does not change. NO if the person cancels.
+ (BOOL)changeAccount:(MLAccount *)account password:(NSString **)password keep:(BOOL *)keep;
- (IBAction)chooseProvider:(id)sender;
- (IBAction)ok:(id)sender;
- (IBAction)cancel:(id)sender;
@end
