// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>
#import "MLMessage.h"

// A message that is being written.
@interface MLDraft : NSObject
// The person that writes.
@property (copy) NSString *name, *address;
// As they are written: names and addresses with commas between them.
@property (copy) NSString *to, *cc, *bcc, *subject, *text;
// Of MLPart.
@property (copy) NSArray *parts;
// Which one it answers, and those before.
@property (copy) NSString *answers, *before;

// One kept with -data:, to go on with it.
- (instancetype)initWithData:(NSData *)raw;
// The answer to a message. mine: the addresses of the person, that does not write to itself.
+ (MLDraft *)answerTo:(MLMessage *)message all:(BOOL)all mine:(NSArray *)mine;
+ (MLDraft *)forwardOf:(MLMessage *)message;
// A link of those of mailto:.
+ (MLDraft *)draftForLink:(NSString *)link;

// All of them, like those of MLAddresses.
- (NSArray *)people;
// The addresses that receive it. nil if one is not good, that is left in wrong.
- (NSArray *)receivers:(NSString **)wrong;
// Whole and ready to travel. The hidden copies are only written in one that is kept.
- (NSData *)dataToKeep:(BOOL)keep;
@end

NSArray *MLPeople(NSString *written);
BOOL MLIsAddress(NSString *address);
// The person as a header or a field has it: "Name" <address>.
NSString *MLPerson(NSString *name, NSString *address);
// The kind of a file, for its name.
NSString *MLTypeOfFile(NSString *name);
