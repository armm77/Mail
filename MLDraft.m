// SPDX-License-Identifier: BSD-2-Clause
#import "MLDraft.h"
#import "MLText.h"
#include <ctype.h>
#include <stdlib.h>
#include <time.h>

@implementation MLDraft

// MARK: - The headers

// Nothing that is written may begin another header.
static NSString *OneLine(NSString *s) {
    // Not those of the system: it takes for one what joins the pieces of a letter.
    static NSCharacterSet *marks;
    if (!marks) {
        NSMutableCharacterSet *set = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0, 32)];
        [set addCharactersInRange:NSMakeRange(127, 33)], [set addCharactersInRange:NSMakeRange(0x2028, 2)];
        marks = set;
    }
    return [[s ?: @"" componentsSeparatedByCharactersInSet:marks] componentsJoinedByString:@" "];
}

static BOOL IsPlain(NSString *s) {
    for (NSUInteger i = 0; i < [s length]; i++) { unichar c = [s characterAtIndex:i]; if (c < 32 || c > 126) return NO; }
    return [s rangeOfString:@"=?"].location == NSNotFound;
}

// Words of any language, as a header can have them: in pieces that do not break a letter.
static NSString *Encoded(NSString *s) {
    s = OneLine(s);
    if (IsPlain(s)) return s;
    NSMutableArray *all = [NSMutableArray array];
    NSMutableData *piece = [NSMutableData data];
    for (NSUInteger i = 0; i < [s length];) {
        NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:i];
        NSData *letter = [[s substringWithRange:r] dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
        if ([piece length] && [piece length] + [letter length] > 42) { [all addObject:[piece base64EncodedStringWithOptions:0]]; [piece setLength:0]; }
        [piece appendData:letter];
        i = NSMaxRange(r);
    }
    [all addObject:[piece base64EncodedStringWithOptions:0]];
    return [NSString stringWithFormat:@"=?utf-8?B?%@?=", [all componentsJoinedByString:@"?=\r\n =?utf-8?B?"]];
}

static NSString *Quoted(NSString *name) {
    name = [name stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    return [NSString stringWithFormat:@"\"%@\"", [name stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
}

NSString *MLPerson(NSString *name, NSString *address) {
    name = [OneLine(name) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (![name length] || [name isEqualToString:address]) return address ?: @"";
    static NSCharacterSet *odd;
    if (!odd) odd = [NSCharacterSet characterSetWithCharactersInString:@"()<>[]:;@\\,.\""];
    return [NSString stringWithFormat:@"%@ <%@>", [name rangeOfCharacterFromSet:odd].length ? Quoted(name) : name, address ?: @""];
}

NSArray *MLPeople(NSString *written) { return MLAddresses([OneLine(written) dataUsingEncoding:NSUTF8StringEncoding]); }

BOOL MLIsAddress(NSString *a) {
    NSArray *two = [a componentsSeparatedByString:@"@"];
    if (!IsPlain(a) || [two count] != 2 || ![two[0] length] || ![two[1] length] || [a length] > 254) return NO;
    return ![a rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" <>()[]\\,;:\""]].length && ![two[1] hasPrefix:@"."] && ![two[1] hasSuffix:@"."];
}

// One in each line, so that none is too long.
static NSString *PeopleHeader(NSString *written) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *who in MLPeople(written)) {
        NSString *name = who[@"name"], *address = who[@"address"];
        if (![name length]) [all addObject:OneLine(address)];
        else [all addObject:[NSString stringWithFormat:@"%@ <%@>", IsPlain(name) ? Quoted(name) : Encoded(name), OneLine(address)]];
    }
    return [all componentsJoinedByString:@",\r\n "];
}

// Those of a header like References, and nothing else that could come with them.
static NSArray *Marks(NSString *header) {
    static NSRegularExpression *mark;
    if (!mark) mark = [NSRegularExpression regularExpressionWithPattern:@"<[!-;=?-~]{3,250}>" options:0 error:NULL];
    NSMutableArray *all = [NSMutableArray array];
    for (NSTextCheckingResult *r in [mark matchesInString:header ?: @"" options:0 range:NSMakeRange(0, [header length])]) [all addObject:[header substringWithRange:r.range]];
    return all;
}

static NSString *Chance(int bytes) {
    NSMutableString *s = [NSMutableString string];
    while (bytes--) [s appendFormat:@"%02x", (unsigned)arc4random_uniform(256)];
    return s;
}

// Always in the names of the standard, whatever the language of the person.
static NSString *Now(void) {
    static const char *const days[] = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
    static const char *const months[] = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    time_t t = time(NULL);
    struct tm a;
    localtime_r(&t, &a);
    long shift = a.tm_gmtoff / 60, size = labs(shift);
    return [NSString stringWithFormat:@"%s, %d %s %d %02d:%02d:%02d %c%02ld%02ld", days[a.tm_wday], a.tm_mday, months[a.tm_mon], a.tm_year + 1900, a.tm_hour, a.tm_min,
        a.tm_sec, shift < 0 ? '-' : '+', size / 60, size % 60];
}

// MARK: - The contents

// In lines of 76 letters that any server lets through: what is not plain goes with its number.
static NSString *Text(NSString *text) {
    text = [[text ?: @"" stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    NSMutableString *out = [NSMutableString string];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
        const unsigned char *p = [data bytes];
        NSUInteger n = [data length], column = 0;
        // Some servers put a mark before a line that begins like this.
        BOOL from = [line hasPrefix:@"From "];
        for (NSUInteger i = 0; i < n; i++) {
            BOOL blank = p[i] == ' ' || p[i] == '\t';
            BOOL plain = (p[i] > 32 && p[i] < 127 && p[i] != '=' && !(from && !i) && !(p[i] == '.' && !column)) || (blank && i + 1 < n);
            if (column + (plain ? 1 : 3) > 75) { [out appendString:@"=\r\n"]; column = 0; if (p[i] == '.') plain = NO; }
            if (plain) [out appendFormat:@"%c", p[i]]; else [out appendFormat:@"=%02X", p[i]];
            column += plain ? 1 : 3;
        }
        [out appendString:@"\r\n"];
    }
    // The last line has no other after it.
    if ([out length] >= 2) [out deleteCharactersInRange:NSMakeRange([out length] - 2, 2)];
    return out;
}

NSString *MLTypeOfFile(NSString *name) {
    static NSDictionary *types;
    if (!types) types = @{ @"txt" : @"text/plain", @"pdf" : @"application/pdf", @"png" : @"image/png", @"jpg" : @"image/jpeg", @"jpeg" : @"image/jpeg",
        @"gif" : @"image/gif", @"tif" : @"image/tiff", @"tiff" : @"image/tiff", @"svg" : @"image/svg+xml", @"webp" : @"image/webp", @"html" : @"text/html", @"htm" : @"text/html",
        @"csv" : @"text/csv", @"zip" : @"application/zip", @"gz" : @"application/gzip", @"rtf" : @"application/rtf", @"mp3" : @"audio/mpeg", @"wav" : @"audio/wav",
        @"mp4" : @"video/mp4", @"ics" : @"text/calendar", @"doc" : @"application/msword", @"xls" : @"application/vnd.ms-excel",
        @"docx" : @"application/vnd.openxmlformats-officedocument.wordprocessingml.document", @"xlsx" : @"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        @"pptx" : @"application/vnd.openxmlformats-officedocument.presentationml.presentation", @"odt" : @"application/vnd.oasis.opendocument.text" };
    return types[[[name pathExtension] lowercaseString]] ?: @"application/octet-stream";
}

static NSString *NameOfPart(NSString *name) {
    name = OneLine(name);
    if (IsPlain(name)) return [NSString stringWithFormat:@"\r\n filename=%@", Quoted(name)];
    NSData *data = [name dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    const unsigned char *p = [data bytes];
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = 0; i < [data length]; i++) [s appendFormat:isascii(p[i]) && (isalnum(p[i]) || p[i] == '.' || p[i] == '-' || p[i] == '_') ? @"%c" : @"%%%02X", p[i]];
    return [NSString stringWithFormat:@"\r\n filename*=utf-8''%@", s];
}

- (NSData *)dataToKeep:(BOOL)keep {
    NSMutableString *head = [NSMutableString string];
    NSString *name = OneLine(_name);
    [head appendFormat:@"From: %@\r\n", [name length] ? [NSString stringWithFormat:@"%@ <%@>", IsPlain(name) ? Quoted(name) : Encoded(name), _address] : _address];
    NSArray *lines = keep ? @[ @[ @"To", _to ?: @"" ], @[ @"Cc", _cc ?: @"" ], @[ @"Bcc", _bcc ?: @"" ] ] : @[ @[ @"To", _to ?: @"" ], @[ @"Cc", _cc ?: @"" ] ];
    for (NSArray *line in lines) { NSString *who = PeopleHeader(line[1]); if ([who length]) [head appendFormat:@"%@: %@\r\n", line[0], who]; }
    // One needs somebody to go to, although it is not said who.
    if (!keep && ![PeopleHeader(_to) length] && ![PeopleHeader(_cc) length]) [head appendString:@"To: undisclosed-recipients:;\r\n"];
    [head appendFormat:@"Subject: %@\r\nDate: %@\r\n", Encoded(_subject), Now()];
    [head appendFormat:@"Message-ID: <%@@%@>\r\n", Chance(16), [[_address componentsSeparatedByString:@"@"] lastObject]];
    NSArray *answers = Marks(_answers), *before = Marks(_before);
    if ([answers count]) [head appendFormat:@"In-Reply-To: %@\r\n", answers[0]];
    if ([before count] > 12) before = [@[ before[0] ] arrayByAddingObjectsFromArray:[before subarrayWithRange:NSMakeRange([before count] - 11, 11)]];
    if ([before count]) [head appendFormat:@"References: %@\r\n", [before componentsJoinedByString:@"\r\n "]];
    [head appendString:@"MIME-Version: 1.0\r\n"];
    NSString *words = [NSString stringWithFormat:@"Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n%@\r\n", Text(_text)];
    NSMutableData *all = [NSMutableData data];
    void (^add)(NSString *) = ^(NSString *s) { [all appendData:[s dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES]]; };
    if (![_parts count]) { add(head), add(words); return all; }
    // None of the parts can have it inside: "=_" is not of any of the two ways they are written.
    NSString *edge = [@"=_" stringByAppendingString:Chance(12)];
    add(head), add([NSString stringWithFormat:@"Content-Type: multipart/mixed; boundary=\"%@\"\r\n\r\n--%@\r\n", edge, edge]), add(words), add(@"\r\n");
    for (MLPart *part in _parts) {
        // A whole message inside may not go wrapped, and somebody could take another kind for what it is not.
        NSString *type = part.type ?: @"";
        if (!IsPlain(type) || [type hasPrefix:@"message/"] || [type hasPrefix:@"multipart/"] || [type rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" ;\"()<>"]].length
            || [[type componentsSeparatedByString:@"/"] count] != 2) type = @"application/octet-stream";
        add([NSString stringWithFormat:@"--%@\r\nContent-Type: %@\r\nContent-Transfer-Encoding: base64\r\nContent-Disposition: attachment;%@\r\n\r\n", edge, type, NameOfPart(part.name)]);
        [all appendData:[part.data ?: [NSData data] base64EncodedDataWithOptions:NSDataBase64Encoding76CharacterLineLength | NSDataBase64EncodingEndLineWithCarriageReturn | NSDataBase64EncodingEndLineWithLineFeed]];
        add(@"\r\n");
    }
    add([NSString stringWithFormat:@"--%@--\r\n", edge]);
    return all;
}

- (NSArray *)people { return MLPeople([@[ _to ?: @"", _cc ?: @"", _bcc ?: @"" ] componentsJoinedByString:@", "]); }

- (NSArray *)receivers:(NSString **)wrong {
    NSMutableArray *all = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSString *line in @[ _to ?: @"", _cc ?: @"", _bcc ?: @"" ]) for (NSDictionary *who in MLPeople(line)) {
        NSString *address = who[@"address"];
        if (!MLIsAddress(address)) { *wrong = [address length] ? address : who[@"name"]; return nil; }
        if ([seen containsObject:[address lowercaseString]]) continue;
        [seen addObject:[address lowercaseString]];
        [all addObject:address];
    }
    return all;
}

// MARK: - From another

static NSString *Joined(NSArray *people, NSSet *without) {
    NSMutableArray *all = [NSMutableArray array];
    NSMutableSet *seen = [without mutableCopy];
    for (NSDictionary *who in people) {
        NSString *address = who[@"address"];
        if (![address length] || [seen containsObject:[address lowercaseString]]) continue;
        [seen addObject:[address lowercaseString]];
        [all addObject:MLPerson(who[@"name"], address)];
    }
    return [all componentsJoinedByString:@", "];
}

// Of one that is kept nothing is lost, although it is not an address yet.
static NSString *AsWritten(NSArray *people) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *who in people) [all addObject:[who[@"address"] length] ? MLPerson(who[@"name"], who[@"address"]) : who[@"name"]];
    return [all componentsJoinedByString:@", "];
}

- (instancetype)initWithData:(NSData *)raw {
    if ((self = [super init])) {
        MLMessage *m = [[MLMessage alloc] initWithData:raw];
        NSDictionary *from = [[m people:@"from"] firstObject];
        _name = from[@"name"], _address = from[@"address"];
        _to = AsWritten([m people:@"to"]), _cc = AsWritten([m people:@"cc"]), _bcc = AsWritten([m people:@"bcc"]);
        _subject = m.subject, _parts = m.parts, _answers = [m header:@"in-reply-to"], _before = [m header:@"references"];
        _text = [m.text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        // That of the end was put to keep it.
        if ([_text hasSuffix:@"\n"]) _text = [_text substringToIndex:[_text length] - 1];
    }
    return self;
}

static NSString *When(MLMessage *m) {
    if (!m.date) return nil;
    time_t t = [m.date timeIntervalSince1970];
    struct tm a;
    char text[80];
    localtime_r(&t, &a);
    strftime(text, sizeof text, "%A, %B %e, %Y, %H:%M", &a);
    return [@(text) stringByReplacingOccurrencesOfString:@"  " withString:@" "];
}

static NSString *Subject(MLMessage *m, NSString *mark, NSString *others) {
    NSString *s = [m.subject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSRange had = [s rangeOfString:[NSString stringWithFormat:@"^(%@)\\s*:", others] options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
    return had.length ? s : [NSString stringWithFormat:@"%@: %@", mark, s ?: @""];
}

+ (MLDraft *)answerTo:(MLMessage *)m all:(BOOL)all mine:(NSArray *)mine {
    MLDraft *d = [MLDraft new];
    NSMutableSet *own = [NSMutableSet set];
    for (NSString *a in mine) [own addObject:[a lowercaseString]];
    NSArray *from = [m people:@"from"], *back = [m people:@"reply-to"];
    if (![back count]) back = from;
    // To go on with what the person wrote, it is for those that received it.
    BOOL isMine = [from count] && [own containsObject:[from[0][@"address"] lowercaseString]];
    if (isMine) back = [m people:@"to"];
    d.to = Joined(back, isMine || !all ? [NSSet set] : own);
    if (![d.to length]) d.to = Joined(back, [NSSet set]);
    if (all) {
        NSMutableSet *without = [own mutableCopy];
        for (NSDictionary *who in back) [without addObject:[who[@"address"] lowercaseString]];
        d.cc = Joined([(isMine ? @[] : [m people:@"to"]) arrayByAddingObjectsFromArray:[m people:@"cc"]], without);
    }
    d.subject = Subject(m, @"Re", @"re|aw|sv|rv");
    d.answers = [Marks([m header:@"message-id"]) firstObject];
    NSArray *before = Marks([m header:@"references"]);
    if (![before count]) before = Marks([m header:@"in-reply-to"]);
    d.before = [[before arrayByAddingObjectsFromArray:d.answers ? @[ d.answers ] : @[]] componentsJoinedByString:@" "];
    NSDictionary *who = [from firstObject];
    NSString *name = [who[@"name"] length] ? who[@"name"] : who[@"address"] ?: @"somebody", *when = When(m);
    NSMutableString *text = [NSMutableString stringWithFormat:@"\n\n%@%@ wrote:\n", when ? [NSString stringWithFormat:@"On %@, ", when] : @"", name];
    NSString *said = [[m.text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSArray *lines = [said componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < [lines count]; i++) {
        // What was signed is not repeated, but what it answered, that may go after it, is: with the line that says whose it was.
        if ([lines[i] isEqualToString:@"-- "]) {
            NSUInteger sign = i++;
            while (i < [lines count] && ![lines[i] hasPrefix:@">"]) i++;
            if (i == [lines count]) break;
            if (i - 1 > sign && [lines[i - 1] length]) i--;
        }
        NSString *line = lines[i];
        [text appendFormat:[line hasPrefix:@">"] ? @">%@\n" : [line length] ? @"> %@\n" : @">%@\n", line];
    }
    d.text = text;
    return d;
}

+ (MLDraft *)forwardOf:(MLMessage *)m {
    MLDraft *d = [MLDraft new];
    d.subject = Subject(m, @"Fwd", @"fwd|fw|rv");
    NSMutableString *text = [NSMutableString stringWithString:@"\n\n---------- Forwarded message ----------\n"];
    NSSet *none = [NSSet set];
    [text appendFormat:@"From: %@\n", Joined([m people:@"from"], none)];
    if (When(m)) [text appendFormat:@"Date: %@\n", When(m)];
    [text appendFormat:@"Subject: %@\nTo: %@\n", m.subject, Joined([m people:@"to"], none)];
    if ([[m people:@"cc"] count]) [text appendFormat:@"Cc: %@\n", Joined([m people:@"cc"], none)];
    [text appendFormat:@"\n%@", [m.text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]];
    d.text = text;
    d.parts = m.parts;
    return d;
}

+ (MLDraft *)draftForLink:(NSString *)link {
    if (![[link lowercaseString] hasPrefix:@"mailto:"]) return nil;
    MLDraft *d = [MLDraft new];
    NSString *(^plain)(NSString *) = ^(NSString *s) { return [s stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: @""; };
    NSArray *two = [[link substringFromIndex:7] componentsSeparatedByString:@"?"];
    d.to = plain(two[0]);
    if ([two count] > 1) for (NSString *one in [[[two subarrayWithRange:NSMakeRange(1, [two count] - 1)] componentsJoinedByString:@"?"] componentsSeparatedByString:@"&"]) {
        NSRange at = [one rangeOfString:@"="];
        if (!at.length) continue;
        NSString *what = [[one substringToIndex:at.location] lowercaseString], *value = plain([one substringFromIndex:NSMaxRange(at)]);
        // Only these: a page could ask to attach a file, or to hide a copy.
        if ([what isEqualToString:@"to"]) d.to = [d.to length] ? [NSString stringWithFormat:@"%@, %@", d.to, value] : value;
        if ([what isEqualToString:@"cc"]) d.cc = value;
        if ([what isEqualToString:@"subject"]) d.subject = OneLine(value);
        if ([what isEqualToString:@"body"]) d.text = [value stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    }
    d.to = OneLine(d.to), d.cc = OneLine(d.cc);
    return d;
}
@end
