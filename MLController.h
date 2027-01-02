// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLServer.h"

// Its panels have the keyboard from the start.
@interface MLApplication : NSApplication
@end

// The application: its accounts and what is done with them.
@interface MLController : NSObject {
    IBOutlet NSWindow *infoPanel;
    IBOutlet NSTextField *versionText, *copyrightText;
}
- (IBAction)showInfoPanel:(id)sender;
- (void)showMail:(id)sender;
- (void)addAccount:(id)sender;
- (void)removeAccount:(id)sender;
- (void)editAccount:(id)sender;
- (void)newMessage:(id)sender;
- (void)openDraft:(id)sender;
- (void)editPictures:(id)sender;
- (void)editAddresses:(id)sender;
- (void)editMaster:(id)sender;
- (void)toggleSounds:(id)sender;
@end
