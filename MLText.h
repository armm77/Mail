// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>

// The words of the headers and of the parts of a message, whatever they were written in.

// Bytes in a charset of those of the mail. It always gives something.
NSString *MLStringFromBytes(NSData *bytes, NSString *charset);
// =?utf-8?Q?...?=, and what comes without it.
NSString *MLDecodedHeader(NSData *raw);
// The names of the mailboxes come in a UTF-7 of their own.
NSString *MLMailboxName(NSString *raw);
// "Name <address>, ...", raw: a name may have commas inside once it is read. Each is @{ name, address }; the name may be empty.
NSArray *MLAddresses(NSData *raw);
// The name of the first one, or its address.
NSString *MLShortAddress(NSData *raw);
// Seconds since 1970, or 0.
NSTimeInterval MLDateOfHeader(NSString *header);
// The headers of a message: their names in small letters; the values, raw and in a single line.
NSDictionary *MLHeaders(NSData *raw);
