// SPDX-License-Identifier: BSD-2-Clause
#import <AppKit/AppKit.h>
#import "MLStore.h"

// The messages that answer one another, by what each one says that it answers, and never by its subject. Each conversation is
// an array of them, in the order that they had; and the conversations go in the order of their first ones.
NSArray *MLConversations(NSArray *summaries);

// What an In-Reply-To or a References names, without repeating: of very long ones, the first and the last.
NSString *MLReferences(NSString *references, NSString *answers);

typedef enum { MLFoldNone, MLFoldClosed, MLFoldOpen } MLFold;

// The name in the list of messages, with what opens the conversation and how many it has.
@interface MLNameCell : NSTextFieldCell
@property MLFold fold;
@property CGFloat indent;
@property NSUInteger count;
@end
// The part of the cell that opens it.
extern const CGFloat MLFoldWidth;
