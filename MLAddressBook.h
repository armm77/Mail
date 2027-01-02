// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>

// The people that the person writes to, in a file that only its owner can read. Those who write are not added by
// themselves: anybody can write, and it is who you answer that matters. People are like those of MLAddresses.
@interface MLAddressBook : NSObject
// That of Mail.
+ (MLAddressBook *)shared;
- (instancetype)initWithFile:(NSString *)file;
// Name and address of each one, by name.
@property (copy) NSArray *people;
- (BOOL)has:(NSString *)address;
- (void)add:(NSDictionary *)person;
// Somebody was written to, then. A name that is there already stays. Each one: @"name", @"address" and maybe @"date".
- (void)wroteTo:(NSArray *)people;
// Those whose name or address have words that begin so, the ones most written to first.
- (NSArray *)peopleFor:(NSString *)words most:(NSUInteger)most;
// The accounts whose sent mail was looked at already, that is done once.
- (BOOL)knows:(NSString *)account;
- (void)setKnows:(BOOL)knows account:(NSString *)account;
// If those that are written to are added.
+ (BOOL)learns;
+ (void)setLearns:(BOOL)learns;
@end

// The panel where it is changed.
@interface MLAddressPanel : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
    IBOutlet NSWindow *window;
    IBOutlet NSTableView *peopleTable;
    IBOutlet NSTextField *nameField, *addressField;
    IBOutlet NSButton *learnButton, *removeButton;
}
+ (void)change:(MLAddressBook *)book;
- (IBAction)addPerson:(id)sender;
- (IBAction)removePerson:(id)sender;
- (IBAction)ok:(id)sender;
- (IBAction)cancel:(id)sender;
@end
