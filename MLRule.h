// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>

// What the rules look at of a message. Each one is a list of ways to say it: the address, the name, and both.
@interface MLLetter : NSObject
@property (copy) NSArray *from, *to, *subject;
// From its headers, as they came.
- (instancetype)initWithHeaders:(NSData *)raw;
@end

typedef enum { MLRuleFrom, MLRuleTo, MLRuleSubject } MLRuleWhere;
typedef enum { MLRuleHas, MLRuleHasNot, MLRuleIs, MLRuleBegins } MLRuleHow;

// What to do with the messages that arrive and are like this.
@interface MLRule : NSObject <NSCopying>
@property MLRuleWhere where;
@property MLRuleHow how;
@property (copy) NSString *words;
// The path of the mailbox where it goes, or empty.
@property (copy) NSString *to;
@property BOOL marksRead, flags;
- (instancetype)initWithDictionary:(NSDictionary *)saved;
@property (readonly) NSDictionary *dictionary;
// It looks for something, and does something with it.
@property (readonly) BOOL isWhole;
- (BOOL)fits:(MLLetter *)letter;
@end
