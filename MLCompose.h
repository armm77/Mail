// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLServer.h"
#import "MLDraft.h"

@class MLCompose;
@protocol MLComposeOwner
@property (readonly) NSArray *servers;
- (NSString *)draftDirectory;
// YES if it can be tried again.
- (BOOL)windowAsksPassword:(MLServer *)server saying:(NSString *)why;
// That of the server that sends.
- (void)composeTrusts:(MLServer *)server print:(NSString *)print;
- (void)compose:(MLCompose *)compose sent:(NSData *)raw by:(MLServer *)server;
- (void)composeEnded:(MLCompose *)compose;
@end

// The window of a message that is being written.
@interface MLCompose : NSObject <NSWindowDelegate> {
    IBOutlet NSWindow *window;
    IBOutlet NSPopUpButton *fromPopUp, *partPopUp;
    IBOutlet NSTextField *toField, *ccField, *bccField, *subjectField, *statusText;
    IBOutlet NSTextView *textView;
    IBOutlet NSButton *sendButton, *attachButton, *removeButton;
}
// file: where it was kept, if it was. signs: to put the signature of the account, that one that is gone on with has already.
- (instancetype)initWithDraft:(MLDraft *)draft server:(MLServer *)server file:(NSString *)file signs:(BOOL)signs owner:(id<MLComposeOwner>)owner;
@property (readonly) MLServer *server;
@property (readonly) NSString *file;
// Those that receive it, like those of MLAddresses.
@property (readonly) NSArray *people;
// The message that it answers, if it is an answer.
@property (readonly) NSString *answers;
- (void)show;
// It asks what to do with what is not kept. NO if the window goes on.
- (BOOL)mayClose;
- (IBAction)send:(id)sender;
- (IBAction)chooseSender:(id)sender;
- (IBAction)attach:(id)sender;
- (IBAction)removePart:(id)sender;
- (IBAction)saveDraft:(id)sender;
@end
