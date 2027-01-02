// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>
#import "MLStore.h"
#import "MLRule.h"

// How to get to an account.
@interface MLAccount : NSObject
- (instancetype)initWithDictionary:(NSDictionary *)saved;
@property (copy) NSString *name, *address, *user, *host;
@property int port;
// The print of a certificate that nobody known vouches for and the person accepted.
@property (copy) NSString *trusted;
// To send: the name that others see, and the server.
@property (copy) NSString *fullName, *outHost, *outTrusted;
@property int outPort;
// What goes at the end of what the person writes, without the line of the two dashes.
@property (copy) NSString *signature;
// Of MLRule: the first one that fits is the one that counts.
@property (copy) NSArray *rules;
// Only for a server with strange ports.
@property BOOL outStartsClear;
@property (readonly) NSDictionary *dictionary;
@end

NSString *MLOwnName(void);
// Without blank lines around, nor the line of the two dashes if somebody wrote it: it is put by itself.
NSString *MLCleanSignature(NSString *written);

extern NSString *const MLErrorDomain;
enum { MLErrorNetwork = 1, MLErrorCertificate, MLErrorPassword, MLErrorServer };
// In the error of a certificate: its print, to accept it.
extern NSString *const MLErrorPrint;

// Messages that went to another mailbox, to be able to bring them back. The numbers that they have there are known
// when the server says it.
@interface MLMove : NSObject
@property (readonly, copy) NSString *from, *to;
@end

@class MLServer;
// All of it comes in the main thread.
@protocol MLServerDelegate
- (void)serverChangedMailboxes:(MLServer *)server;
- (void)server:(MLServer *)server changedMailbox:(NSString *)path;
// nil when it ends.
- (void)server:(MLServer *)server isDoing:(NSString *)what;
- (void)server:(MLServer *)server failed:(NSError *)error;
// Messages that could not be moved or deleted: they are again where they were.
- (void)server:(MLServer *)server couldNot:(NSString *)what because:(NSString *)why;
// They were brought back, with these numbers. They are seen when the mailbox is read again.
- (void)server:(MLServer *)server left:(NSIndexSet *)uids in:(NSString *)path;
// How many came to the inbox that nobody read; not those that Mail itself brought there.
- (void)server:(MLServer *)server received:(NSUInteger)count;
// New ones in the inbox, for the rules of the account: number -> MLLetter.
- (void)server:(MLServer *)server arrived:(NSDictionary *)letters in:(NSString *)path;
@end

// The conversation with an IMAP server, in a thread of its own. It reads without
// changing anything: the mailboxes are opened with EXAMINE and the messages asked for with PEEK. Only what the person
// orders opens one to change it, and only the messages that it chose are touched.
@interface MLServer : NSObject
- (instancetype)initWithAccount:(MLAccount *)account store:(MLStore *)store;
@property (readonly) MLAccount *account;
@property (readonly) MLStore *store;
@property (weak) id<MLServerDelegate> delegate;
// Only in memory.
@property (copy) NSString *password;

- (void)readMailboxes;
- (void)readMailbox:(NSString *)path;
// What each message answers, of those that were kept before without it.
- (void)readReferencesOf:(NSString *)path;
// It goes before anything else that is waiting. nil if it could not be.
- (void)readMessage:(unsigned)uid of:(NSString *)path then:(void (^)(NSData *raw))then;
// What the rules need to know of them: number -> MLLetter. nil if it could not be.
- (void)readLetters:(NSIndexSet *)uids of:(NSString *)path then:(void (^)(NSDictionary *letters))then;
// Those that have all the words, in what they say or in who and what they are about: the server looks, that has them
// whole. Only the last thing that was asked for is looked for. nil if it could not be.
- (void)search:(NSString *)words in:(NSString *)path then:(void (^)(NSIndexSet *uids))then;
// Who the last messages of one were for, each with the date of its message, for the addresses. nil if it could not be.
- (void)readReceiversOf:(NSString *)path then:(void (^)(NSArray *people))then;
// In the mailbox of what was sent, for the servers that do not do it by themselves.
- (void)leaveCopy:(NSData *)raw then:(void (^)(BOOL left))then;
// These are seen at once in the store, and go to the server later; if it cannot be, they are undone.
- (void)mark:(MLMark)mark as:(BOOL)on messages:(NSIndexSet *)uids of:(NSString *)path;
- (MLMove *)moveMessages:(NSIndexSet *)uids of:(NSString *)path to:(NSString *)other;
// It gives that of now, to do it again.
- (MLMove *)undoMove:(MLMove *)move;
// For ever.
- (void)eraseMessages:(NSIndexSet *)uids of:(NSString *)path;
// To empty one: first all that there is in the server now, seen here or not, and which mailbox it was; nil if it could
// not be. Then only those are erased: what arrives meanwhile stays.
- (void)lookAtAllOf:(NSString *)path then:(void (^)(NSIndexSet *uids, unsigned validity))then;
- (void)eraseAll:(NSIndexSet *)uids of:(NSString *)path validity:(unsigned)validity;
// The changes that the server does not know yet.
@property (readonly) NSUInteger changes;
- (void)stop;
@end
