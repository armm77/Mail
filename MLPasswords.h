// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>

// The passwords that the person wants to keep, in a file that only its owner can read. With a master password they are
// encrypted, and without it nobody can read them: neither who takes the disk nor another program of the same person.
@interface MLPasswords : NSObject
- (instancetype)initWithFile:(NSString *)file;
@property (readonly) BOOL hasMaster;
// It has one, and it was not said yet: nothing is known and nothing can be kept.
@property (readonly) BOOL isLocked;
// NO if it is not that one.
- (BOOL)unlockWith:(NSString *)master;
// Another, or nil to keep them as they are. NO if it could not be written, and then nothing changes.
- (BOOL)setMaster:(NSString *)master;
- (BOOL)isMaster:(NSString *)master;
- (NSString *)passwordFor:(NSString *)key;
// nil to forget it.
- (BOOL)keep:(NSString *)password for:(NSString *)key;
// Those of the accounts that are not there any more go.
- (void)keepOnly:(NSArray *)keys;
// All of them, and the master one.
- (BOOL)forgetAll;
@end
