// SPDX-License-Identifier: BSD-2-Clause
#import "MLSender.h"
#import "MLSecure.h"
#import "MLText.h"
#include <signal.h>

static NSError *Because(int code, NSString *why, NSDictionary *more) {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:why forKey:NSLocalizedDescriptionKey];
    if (more) [info addEntriesFromDictionary:more];
    return [NSError errorWithDomain:MLErrorDomain code:code userInfo:info];
}

static NSString *Words(mailsmtp *smtp) {
    NSString *said = smtp->response ? MLStringFromBytes([NSData dataWithBytes:smtp->response length:strlen(smtp->response)], nil) : @"";
    return [[said componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

static NSError *Refused(mailsmtp *smtp, int code, NSString *what) {
    if (code == MAILSMTP_ERROR_STREAM) return Because(MLErrorNetwork, @"The connection was lost. The message was not sent.", nil);
    return Because(MLErrorServer, [NSString stringWithFormat:@"%@ %@", what, Words(smtp)], nil);
}

// The greeting, and what the server knows how to do. That of libetpan does not work by IPv6, and it tells the address
// or the name of this computer, that nobody needs.
static NSError *Greet(mailsmtp *smtp) {
    static const char hello[] = "EHLO [127.0.0.1]\r\n";
    NSError *lost = Because(MLErrorNetwork, @"The connection was lost. The message was not sent.", nil), *error = nil;
    if (mailstream_write(smtp->stream, hello, sizeof hello - 1) < 0 || mailstream_flush(smtp->stream) < 0) return lost;
    smtp->esmtp = MAILSMTP_ESMTP, smtp->auth = MAILSMTP_AUTH_CHECKED, smtp->smtp_max_msg_size = 0;
    MMAPString *buffer = mmap_string_new("");
    for (int i = 0;; i++) {
        const char *line = i < 200 ? mailstream_read_line_remove_eol(smtp->stream, buffer) : NULL;
        if (!line) { error = lost; break; }
        if (strncmp(line, "250", 3) || (line[3] && line[3] != ' ' && line[3] != '-')) {
            error = Because(MLErrorServer, [@"The server does not want to talk: " stringByAppendingString:MLStringFromBytes([NSData dataWithBytes:line length:strlen(line)], nil)], nil);
            break;
        }
        NSString *said = line[3] ? [MLStringFromBytes([NSData dataWithBytes:line + 4 length:strlen(line + 4)], nil) uppercaseString] : @"";
        // Some old ones write AUTH=.
        NSArray *words = [[said stringByReplacingOccurrencesOfString:@"=" withString:@" "] componentsSeparatedByString:@" "];
        if (i && [words[0] isEqualToString:@"STARTTLS"]) smtp->esmtp |= MAILSMTP_ESMTP_STARTTLS;
        if (i && [words[0] isEqualToString:@"SIZE"] && [words count] > 1) smtp->esmtp |= MAILSMTP_ESMTP_SIZE, smtp->smtp_max_msg_size = MAX(0, [words[1] longLongValue]);
        if (i && [words[0] isEqualToString:@"AUTH"]) {
            if ([words containsObject:@"PLAIN"]) smtp->auth |= MAILSMTP_AUTH_PLAIN;
            if ([words containsObject:@"LOGIN"]) smtp->auth |= MAILSMTP_AUTH_LOGIN;
        }
        if (line[3] != '-') break;
    }
    mmap_string_free(buffer);
    return error;
}

// The conversation until it is known who it is and that nobody else hears.
static NSError *Reach(mailsmtp *smtp, MLAccount *account) {
    NSString *host = account.outHost, *print = @"", *why = nil;
    // By these two ports it begins in the clear, and it is encrypted after asking for it.
    BOOL later = account.outPort == 587 || account.outPort == 25 || account.outStartsClear;
    NSError *silent = Because(MLErrorNetwork, [NSString stringWithFormat:@"%@ does not answer.", host], nil);
    if (later) {
        if (mailsmtp_socket_connect(smtp, [host UTF8String], account.outPort) != MAILSMTP_NO_ERROR) return silent;
        NSError *error = Greet(smtp);
        if (error) return error;
        if (!(smtp->esmtp & MAILSMTP_ESMTP_STARTTLS))
            return Because(MLErrorServer, [NSString stringWithFormat:@"%@ does not encrypt the connection. Nothing was sent to it.", host], nil);
        if (mailsmtp_socket_starttls_with_callback(smtp, MLNamed, (void *)[host UTF8String]) != MAILSMTP_NO_ERROR)
            return Because(MLErrorNetwork, [NSString stringWithFormat:@"The connection with %@ could not be encrypted.", host], nil);
        // What came before the encryption anybody could have written.
        if (smtp->stream->read_buffer_len) return Because(MLErrorServer, [NSString stringWithFormat:@"Somebody meddled in the connection with %@.", host], nil);
    } else if (mailsmtp_ssl_connect_with_callback(smtp, [host UTF8String], account.outPort, MLNamed, (void *)[host UTF8String]) != MAILSMTP_NO_ERROR) return silent;
    if ((why = MLWhyNotCertain(smtp->stream, host, account.outTrusted, &print)))
        return Because(MLErrorCertificate, [NSString stringWithFormat:@"It is not certain that this is %@. %@", host, why], @{ MLErrorPrint : print });
    return Greet(smtp);
}

static NSError *Send(mailsmtp *smtp, NSData *raw, NSString *from, NSArray *receivers, MLAccount *account, NSString *password) {
    NSError *error = Reach(smtp, account);
    if (error) return error;
    int how = smtp->auth & MAILSMTP_AUTH_PLAIN ? MAILSMTP_AUTH_PLAIN : MAILSMTP_AUTH_LOGIN;
    int code = mailsmtp_auth_type(smtp, [account.user UTF8String], [password UTF8String], how);
    if (code == MAILSMTP_ERROR_STREAM) return Refused(smtp, code, @"");
    if (code != MAILSMTP_NO_ERROR) return Because(MLErrorPassword, [NSString stringWithFormat:@"The server refused the name or the password. %@", Words(smtp)], nil);
    if (smtp->smtp_max_msg_size && [raw length] > smtp->smtp_max_msg_size)
        return Because(MLErrorServer, [NSString stringWithFormat:@"The message is too big: it has %.1f MB, and the server takes up to %.1f.", [raw length] / 1048576., smtp->smtp_max_msg_size / 1048576.], nil);
    if ((code = mailsmtp_mail(smtp, [from UTF8String])) != MAILSMTP_NO_ERROR) return Refused(smtp, code, [NSString stringWithFormat:@"The server does not send from %@.", from]);
    // To all or to none: with only some of them nobody would know who has it.
    for (NSString *one in receivers) if ((code = mailsmtp_rcpt(smtp, [one UTF8String])) != MAILSMTP_NO_ERROR)
        return Refused(smtp, code, [NSString stringWithFormat:@"The message was not sent to anybody, because the server refused %@.", one]);
    if ((code = mailsmtp_data(smtp)) != MAILSMTP_NO_ERROR) return Refused(smtp, code, @"The server does not take the message.");
    code = mailsmtp_data_message(smtp, [raw bytes], [raw length]);
    if (code == MAILSMTP_ERROR_STREAM) return Because(MLErrorUncertain, @"The connection was lost at the end, and it is not known if the message was sent. Look for it in the "
        @"mailbox of what was sent, or ask, before you send it again.", nil);
    return code == MAILSMTP_NO_ERROR ? nil : Refused(smtp, code, @"The server refused the message.");
}

@interface MLErrand : NSObject
@property (copy) void (^work)(void);
@end
@implementation MLErrand
- (void)run { @autoreleasepool { _work(); } }
@end

void MLSend(NSData *raw, NSString *from, NSArray *receivers, MLAccount *account, NSString *password, void (^then)(NSError *)) {
    signal(SIGPIPE, SIG_IGN);
    // Those of now: the panel could change them meanwhile.
    MLAccount *own = [[MLAccount alloc] initWithDictionary:account.dictionary];
    own.outStartsClear = account.outStartsClear;
    MLErrand *errand = [MLErrand new], *news = [MLErrand new];
    errand.work = ^{
        mailsmtp *smtp = mailsmtp_new(0, NULL);
        mailsmtp_set_timeout(smtp, 60);
        NSError *error = Send(smtp, raw, from, receivers, own, password);
        news.work = ^{ then(error); };
        [news performSelectorOnMainThread:@selector(run) withObject:nil waitUntilDone:NO];
        // The person does not wait for the farewell.
        mailsmtp_free(smtp);
    };
    [NSThread detachNewThreadSelector:@selector(run) toTarget:errand withObject:nil];
}
