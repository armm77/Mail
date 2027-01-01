// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>
#import "MLServer.h"

// Besides those of MLServer: the connection was cut when everything had been said, and it may have arrived.
enum { MLErrorUncertain = 100 };

// It gives a message to the server that sends it, once, in a thread of its own; it never tries again by itself.
// Then it says so in the main thread: nil if it was accepted for all.
void MLSend(NSData *raw, NSString *from, NSArray *receivers, MLAccount *account, NSString *password, void (^then)(NSError *error));
