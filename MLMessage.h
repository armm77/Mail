// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>

// What comes with a message: a file, or a picture that its page shows.
@interface MLPart : NSObject
@property (copy) NSString *name, *type, *identifier;
@property (strong) NSData *data;
@property BOOL isInline;
@end

// A whole message, already taken apart.
@interface MLMessage : NSObject
- (instancetype)initWithData:(NSData *)raw;
@property (readonly) NSData *data;
// In readable words. Of what is not there, an empty string.
- (NSString *)header:(NSString *)name;
// As it came, and the people of From, To or Cc.
- (NSData *)rawHeader:(NSString *)name;
- (NSArray *)people:(NSString *)name;
@property (readonly) NSString *from, *to, *cc, *subject;
@property (readonly) NSDate *date;
// The text; of one that only has a page, the words of the page.
@property (readonly) NSString *text;
@property (readonly) NSString *html;
@property (readonly) NSArray *parts;
@end

NSString *MLTextOfPage(NSString *html);
