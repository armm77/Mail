// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLMessage.h"

// The domains whose messages always show the pictures of outside; those under them too.
@interface MLPictures : NSObject
+ (NSArray *)domains;
+ (void)setDomains:(NSArray *)domains;
// Of any domain, in the list or not.
+ (BOOL)areOfAll;
+ (void)setOfAll:(BOOL)all;
// As it is kept, from what a person writes; nil if it is not a domain.
+ (NSString *)domainFrom:(NSString *)words;
// Of who wrote it; nil if it cannot be said.
+ (NSString *)domainOf:(MLMessage *)message;
// That of the list which has this one in it, or nil.
+ (NSString *)domainFor:(NSString *)domain;
// NO also if the server that received it says that it is not of whom it says.
+ (BOOL)areShownIn:(MLMessage *)message;
@end

// The panel where the list is changed.
@interface MLPicturesPanel : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
    IBOutlet NSWindow *window;
    IBOutlet NSTableView *domainTable;
    IBOutlet NSTextField *domainField;
    IBOutlet NSButton *allButton, *addButton, *removeButton;
}
// It leaves them kept. NO if the person cancels.
+ (BOOL)changeDomains;
- (IBAction)chooseAll:(id)sender;
- (IBAction)addDomain:(id)sender;
- (IBAction)removeDomain:(id)sender;
- (IBAction)ok:(id)sender;
- (IBAction)cancel:(id)sender;
@end
