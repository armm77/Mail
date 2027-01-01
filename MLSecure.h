// SPDX-License-Identifier: BSD-2-Clause
#import <Foundation/Foundation.h>
#include <libetpan/libetpan.h>

// For the connections of libetpan: it says to the server which of its names is looked for.
void MLNamed(struct mailstream_ssl_context *context, void *host);
// libetpan does not look at the certificate: it is done here, before anything secret is sent. nil if it is certain
// that it is that host; if not, why. The print is always given, and one that the person accepted is good.
NSString *MLWhyNotCertain(mailstream *stream, NSString *host, NSString *trusted, NSString **print);
