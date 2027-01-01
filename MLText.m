// SPDX-License-Identifier: BSD-2-Clause
#import "MLText.h"
#include <iconv.h>
#include <errno.h>
#include <time.h>
#include <strings.h>

static NSString *WithIconv(NSData *bytes, const char *charset) {
    iconv_t c = iconv_open("UTF-8", charset);
    if (c == (iconv_t)-1) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:[bytes length] * 2 + 64];
    char *in = (char *)[bytes bytes], *to = [out mutableBytes];
    size_t left = [bytes length], room = [out length];
    while (left) {
        if (iconv(c, &in, &left, &to, &room) != (size_t)-1) break;
        if (errno == E2BIG || room < 8) {
            size_t used = to - (char *)[out mutableBytes];
            [out increaseLengthBy:[out length]];
            to = (char *)[out mutableBytes] + used;
            room = [out length] - used;
        } else {
            // A wrong byte does not hide the rest.
            in++, left--;
            memcpy(to, "\xef\xbf\xbd", 3);
            to += 3, room -= 3;
        }
    }
    iconv(c, NULL, NULL, &to, &room);
    iconv_close(c);
    [out setLength:to - (char *)[out mutableBytes]];
    return [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
}

NSString *MLStringFromBytes(NSData *bytes, NSString *charset) {
    if (![bytes length]) return @"";
    NSString *name = [[charset stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\"'"]] lowercaseString];
    BOOL plain = ![name length] || [@[ @"us-ascii", @"ascii", @"utf-8", @"utf8", @"unknown-8bit", @"x-unknown", @"8bit" ] containsObject:name];
    if (plain) {
        NSString *text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
        if (text) return text;
        if (![name hasPrefix:@"utf"]) name = @"windows-1252";
    }
    // Those that say latin1 write the quotes of Windows.
    if ([name isEqualToString:@"iso-8859-1"] || [name isEqualToString:@"latin1"]) name = @"windows-1252";
    if ([name isEqualToString:@"gb2312"] || [name isEqualToString:@"gbk"]) name = @"gb18030";
    if ([name isEqualToString:@"ks_c_5601-1987"]) name = @"cp949";
    const char *c = [name UTF8String];
    NSString *text = c ? WithIconv(bytes, c) : nil;
    return text ?: [[NSString alloc] initWithData:bytes encoding:NSISOLatin1StringEncoding] ?: @"";
}

static int Hex(int c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'A' && c <= 'F' ? c - 'A' + 10 : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1; }

static NSData *Base64(const char *s, size_t n) {
    NSMutableData *out = [NSMutableData dataWithCapacity:n];
    unsigned v = 0, bits = 0;
    for (size_t i = 0; i < n; i++) {
        int c = s[i], d = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52
            : c == '+' ? 62 : c == '/' || c == ',' ? 63 : -1;
        if (d < 0) continue;
        v = v << 6 | d, bits += 6;
        if (bits >= 8) { unsigned char b = v >> (bits -= 8); [out appendBytes:&b length:1]; }
    }
    return out;
}

NSString *MLDecodedHeader(NSData *raw) {
    const char *p = [raw bytes], *end = p + [raw length];
    NSMutableString *all = [NSMutableString string];
    // A letter may be cut between two words: those that follow each other are put together before they are read.
    NSMutableData *held = [NSMutableData data], *plain = [NSMutableData data];
    NSString *charset = nil;
    while (p < end) {
        const char *a, *b, *c;
        if (end - p > 6 && p[0] == '=' && p[1] == '?' && (a = memchr(p + 2, '?', end - p - 2)) && end - a > 3 && a[2] == '?'
            && strchr("qQbB", a[1]) && (b = a + 3)) {
            for (c = b; c + 1 < end && !(c[0] == '?' && c[1] == '='); c++) if (*c == ' ' && c == b) break;
            if (c + 1 < end && c[0] == '?') {
                NSString *one = [[NSString alloc] initWithBytes:p + 2 length:a - p - 2 encoding:NSASCIIStringEncoding] ?: @"";
                one = [[one componentsSeparatedByString:@"*"][0] lowercaseString];
                // Only blanks between two words: they do not count.
                BOOL blank = YES;
                for (NSUInteger i = 0; i < [plain length]; i++) if (!strchr(" \t\r\n", ((char *)[plain bytes])[i])) blank = NO;
                if (!(blank && charset)) {
                    if (charset) [all appendString:MLStringFromBytes(held, charset)], [held setLength:0];
                    [all appendString:MLStringFromBytes(plain, nil)];
                } else if (![charset isEqualToString:one]) {
                    [all appendString:MLStringFromBytes(held, charset)];
                    [held setLength:0];
                }
                [plain setLength:0];
                charset = one;
                if (a[1] == 'b' || a[1] == 'B') [held appendData:Base64(b, c - b)];
                else for (const char *q = b; q < c; q++) {
                    char x = *q == '_' ? ' ' : *q;
                    if (*q == '=' && q + 2 < c + 1 && Hex(q[1]) >= 0 && Hex(q[2]) >= 0) x = Hex(q[1]) << 4 | Hex(q[2]), q += 2;
                    [held appendBytes:&x length:1];
                }
                p = c + 2;
                continue;
            }
        }
        [plain appendBytes:p++ length:1];
    }
    if (charset) [all appendString:MLStringFromBytes(held, charset)];
    [all appendString:MLStringFromBytes(plain, nil)];
    // Nothing that breaks a line or deceives the eye.
    NSMutableCharacterSet *bad = [NSMutableCharacterSet controlCharacterSet];
    [bad addCharactersInRange:NSMakeRange(0x202a, 5)];
    [bad addCharactersInRange:NSMakeRange(0x2066, 4)];
    // These join the pieces of a letter, or part them.
    [bad removeCharactersInRange:NSMakeRange(0x200c, 2)];
    NSRange r;
    while ((r = [all rangeOfCharacterFromSet:bad]).length) [all replaceCharactersInRange:r withString:[all characterAtIndex:r.location] < 32 ? @" " : @""];
    return [all stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

NSString *MLMailboxName(NSString *raw) {
    const char *p = [raw UTF8String];
    NSMutableString *all = [NSMutableString string];
    while (p && *p) {
        const char *end;
        if (*p == '&' && (end = strchr(p, '-'))) {
            if (end == p + 1) [all appendString:@"&"];
            else [all appendString:[[NSString alloc] initWithData:Base64(p + 1, end - p - 1) encoding:NSUTF16BigEndianStringEncoding] ?: @"?"];
            p = end + 1;
        } else {
            const char *next = strchr(p, '&') ?: p + strlen(p);
            if (next == p) next++;
            [all appendString:[[NSString alloc] initWithBytes:p length:next - p encoding:NSUTF8StringEncoding] ?: @"?"];
            p = next;
        }
    }
    return all;
}

static NSString *Readable(NSString *latin) { return MLDecodedHeader([latin dataUsingEncoding:NSISOLatin1StringEncoding] ?: [NSData data]); }

NSArray *MLAddresses(NSData *raw) {
    NSString *header = [[NSString alloc] initWithData:raw ?: [NSData data] encoding:NSISOLatin1StringEncoding];
    NSMutableArray *all = [NSMutableArray array];
    NSMutableString *name = [NSMutableString string], *address = nil;
    NSUInteger n = [header length];
    int deep = 0;
    // A remark between parentheses is a name only when there is no other.
    BOOL remark = NO;
    BOOL quoted = NO;
    for (NSUInteger i = 0; i <= n; i++) {
        unichar c = i < n ? [header characterAtIndex:i] : ',';
        if (i < n && c == '\\' && quoted && i + 1 < n) { [name appendFormat:@"%C", [header characterAtIndex:++i]]; continue; }
        if (i < n && c == '"' && !deep) { quoted = !quoted; continue; }
        if (i < n && quoted) { [name appendFormat:@"%C", c]; continue; }
        if (c == '(') {
            if (!deep++) {
                if (!address && [name rangeOfString:@"@"].length) address = [name mutableCopy], [name setString:@""];
                remark = ![[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length];
            }
            continue;
        }
        if (c == ')' && deep) { deep--; continue; }
        if (i < n && deep) { if (remark) [name appendFormat:@"%C", c]; continue; }
        if (c == '<' && !address) { address = [NSMutableString string]; for (i++; i < n && [header characterAtIndex:i] != '>'; i++) [address appendFormat:@"%C", [header characterAtIndex:i]]; continue; }
        // The name of a group is not a person.
        if (c == ':' && !address) { [name setString:@""]; continue; }
        if (c == ',' || c == ';') {
            NSCharacterSet *blank = [NSCharacterSet whitespaceAndNewlineCharacterSet];
            NSString *who = [name stringByTrimmingCharactersInSet:blank], *where = [address stringByTrimmingCharactersInSet:blank];
            if (!where && [who rangeOfString:@"@"].length) where = who, who = @"";
            if ([where length] || [who length]) [all addObject:@{ @"name" : Readable(who ?: @""), @"address" : Readable(where ?: @"") }];
            [name setString:@""];
            address = nil;
            continue;
        }
        [name appendFormat:@"%C", c];
    }
    return all;
}

NSString *MLShortAddress(NSData *raw) {
    NSDictionary *one = [MLAddresses(raw) firstObject];
    return [one[@"name"] length] ? one[@"name"] : one[@"address"] ?: @"";
}

NSTimeInterval MLDateOfHeader(NSString *header) {
    static const char months[] = "janfebmaraprmayjunjulaugsepoctnovdec";
    const char *s = [header UTF8String];
    if (!s) return 0;
    const char *comma = strchr(s, ',');
    if (comma) s = comma + 1;
    struct tm t = {0};
    char month[4] = "", zone[8] = "";
    int year = 0;
    if (sscanf(s, " %d %3s %d %d:%d:%d %7s", &t.tm_mday, month, &year, &t.tm_hour, &t.tm_min, &t.tm_sec, zone) < 5) return 0;
    if (!zone[0]) sscanf(s, " %*d %*s %*d %*d:%*d %7s", zone);
    const char *m = strcasestr(months, month);
    if (!m || strlen(month) != 3 || (m - months) % 3) return 0;
    t.tm_mon = (m - months) / 3;
    t.tm_year = year < 50 ? year + 100 : year < 1000 ? year : year - 1900;
    int shift = 0;
    if (zone[0] == '+' || zone[0] == '-') {
        int v = atoi(zone + 1);
        shift = (v / 100 * 60 + v % 100) * (zone[0] == '-' ? -60 : 60);
    } else {
        static const struct { const char *name; int hours; } zones[] = { {"EST", -5}, {"EDT", -4}, {"CST", -6}, {"CDT", -5},
            {"MST", -7}, {"MDT", -6}, {"PST", -8}, {"PDT", -7} };
        for (int i = 0; i < 8; i++) if (!strcasecmp(zone, zones[i].name)) shift = zones[i].hours * 3600;
    }
    time_t when = timegm(&t);
    return when == -1 ? 0 : when - shift;
}

NSDictionary *MLHeaders(NSData *raw) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    const char *p = [raw bytes], *end = p + [raw length];
    NSString *name = nil;
    NSMutableData *value = nil;
    while (p <= end) {
        const char *eol = p < end ? memchr(p, '\n', end - p) ?: end : end;
        size_t n = eol - p;
        while (n && p[n - 1] == '\r') n--;
        BOOL goesOn = n && (*p == ' ' || *p == '\t') && name;
        if (goesOn) [value appendBytes:p length:n];
        else {
            // Of those that are repeated the first one counts, except these.
            if (name && (!all[name] || [name isEqualToString:@"to"] || [name isEqualToString:@"cc"])) {
                NSMutableData *whole = [all[name] mutableCopy];
                if (whole) [whole appendBytes:", " length:2], [whole appendData:value];
                all[name] = whole ?: value;
            }
            name = nil;
            const char *colon = n ? memchr(p, ':', n) : NULL;
            if (!n) break;
            if (colon) {
                name = [[[NSString alloc] initWithBytes:p length:colon - p encoding:NSASCIIStringEncoding] lowercaseString];
                name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                value = [NSMutableData dataWithBytes:colon + 1 length:n - (colon + 1 - p)];
            }
        }
        p = eol + 1;
    }
    return all;
}
