// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>

// A mailbox of a server, as it was the last time.
@interface MLMailbox : NSObject
@property long long number;
// That of the server, and that for the person.
@property (copy) NSString *path, *name;
@property (copy) NSString *delimiter;
// inbox, drafts, sent, trash, junk, archive, all, flagged, or nothing.
@property (copy) NSString *use;
@property BOOL canOpen;
@property unsigned validity;
@property unsigned long long change;
// The last message that the rules looked at; -1 if they never did.
@property long long ruled;
@property NSUInteger count, unread;
@end

// A line of the list: what is known without having the message.
@interface MLSummary : NSObject
@property unsigned uid;
@property (copy) NSString *from, *to, *subject, *identifier;
// Those that it says that it answers, apart; nil if they were not asked for.
@property (copy) NSString *references;
@property NSTimeInterval date;
@property unsigned size;
@property BOOL isRead, isFlagged, isAnswered, isDeleted, hasParts;
@end

// The marks that a message can have.
typedef enum { MLMarkRead, MLMarkFlagged, MLMarkAnswered, MLMarkDeleted } MLMark;

// The mail of an account in this computer. It can be used from any thread.
@interface MLStore : NSObject
- (instancetype)initWithDirectory:(NSString *)directory;
@property (readonly) NSString *directory;

// In the order that they are shown.
- (NSArray *)mailboxes;
- (MLMailbox *)mailboxAtPath:(NSString *)path;
// Those that the server has now: the others are forgotten.
- (void)setMailboxes:(NSArray *)mailboxes;
- (void)saveStateOf:(MLMailbox *)box;
// The numbers of the messages are others: nothing of it serves.
- (void)empty:(MLMailbox *)box;

// Newest first. With words, those that have them in the names or in the subject.
- (NSArray *)summariesIn:(MLMailbox *)box matching:(NSString *)words;
// Those too, have them or not.
- (NSArray *)summariesIn:(MLMailbox *)box matching:(NSString *)words or:(NSIndexSet *)uids;
- (NSIndexSet *)uidsIn:(MLMailbox *)box;
- (void)addSummaries:(NSArray *)summaries to:(MLMailbox *)box;
// uid -> summary with the marks of now.
- (void)setMarks:(NSArray *)summaries in:(MLMailbox *)box;
// Those of before did not keep what they answer.
- (NSIndexSet *)uidsWithoutReferencesIn:(MLMailbox *)box;
- (void)setReferences:(NSArray *)summaries in:(MLMailbox *)box;
- (void)removeUids:(NSIndexSet *)uids from:(MLMailbox *)box;
// It says which of them were not already like that.
- (NSIndexSet *)setMark:(MLMark)mark to:(BOOL)on of:(NSIndexSet *)uids in:(MLMailbox *)box;
// Those that came after that one.
- (NSArray *)summariesIn:(MLMailbox *)box after:(long long)uid;
- (void)setRuled:(long long)uid of:(MLMailbox *)box;
// The ones that Mail brings to a mailbox come as new, but they are not: the rules leave them alone. What says which they are is
// that of keysOf:in:. wasBrought: forgets it once it is asked.
- (NSArray *)keysOf:(NSIndexSet *)uids in:(MLMailbox *)box;
- (void)noteBrought:(NSArray *)keys;
- (BOOL)wasBrought:(MLSummary *)message;
// Where the message with that identifier is: path -> uids.
- (NSDictionary *)placesOf:(NSString *)identifier;

- (NSData *)messageWithUid:(unsigned)uid in:(MLMailbox *)box;
- (void)saveMessage:(NSData *)raw uid:(unsigned)uid in:(MLMailbox *)box;
@end
