// SPDX-License-Identifier: BSD-2-Clause
#import "MLMessage.h"
#import "MLText.h"
#include <libetpan/libetpan.h>

@implementation MLPart
@end

@implementation MLMessage {
    NSDictionary *_headers;
    NSMutableString *_plain, *_page;
    NSMutableArray *_parts;
}

static NSString *S(const char *s) { return s ? MLStringFromBytes([NSData dataWithBytes:s length:strlen(s)], nil) : nil; }

static NSString *TypeOf(struct mailmime *m) {
    struct mailmime_content *c = m->mm_content_type;
    if (!c || !c->ct_type) return @"text/plain";
    static NSString *const kinds[] = { @"text", @"image", @"audio", @"video", @"application" };
    NSString *kind = @"application";
    if (c->ct_type->tp_type == MAILMIME_TYPE_DISCRETE_TYPE && c->ct_type->tp_data.tp_discrete_type) {
        int t = c->ct_type->tp_data.tp_discrete_type->dt_type - MAILMIME_DISCRETE_TYPE_TEXT;
        if (t >= 0 && t < 5) kind = kinds[t];
    } else if (c->ct_type->tp_type == MAILMIME_TYPE_COMPOSITE_TYPE && c->ct_type->tp_data.tp_composite_type
        && c->ct_type->tp_data.tp_composite_type->ct_type == MAILMIME_COMPOSITE_TYPE_MULTIPART) kind = @"multipart";
    else kind = @"message";
    return [[NSString stringWithFormat:@"%@/%@", kind, S(c->ct_subtype) ?: @"octet-stream"] lowercaseString];
}

// The bytes of a part, without what it was wrapped in to travel.
static NSData *Contents(struct mailmime *m) {
    struct mailmime_data *d = m->mm_data.mm_single;
    if (m->mm_type != MAILMIME_SINGLE || !d || d->dt_type != MAILMIME_DATA_TEXT) return [NSData data];
    size_t at = 0, length = 0;
    char *out = NULL;
    int how = d->dt_encoding;
    if (d->dt_encoded && mailmime_part_parse(d->dt_data.dt_text.dt_data, d->dt_data.dt_text.dt_length, &at, how, &out, &length)
        == MAILIMF_NO_ERROR && out) {
        NSData *data = [NSData dataWithBytes:out length:length];
        mailmime_decoded_part_free(out);
        return data;
    }
    return [NSData dataWithBytes:d->dt_data.dt_text.dt_data length:d->dt_data.dt_text.dt_length];
}

- (void)_take:(struct mailmime *)m {
    if (m->mm_type == MAILMIME_MULTIPLE) {
        NSString *type = TypeOf(m);
        clist *all = m->mm_data.mm_multipart.mm_mp_list;
        if ([type isEqualToString:@"multipart/alternative"]) {
            // The same in several ways: of each one the text and the page, not twice the same.
            NSMutableString *plain = _plain, *page = _page, *plains = [NSMutableString string], *pages = [NSMutableString string];
            for (clistiter *i = clist_begin(all); i; i = clist_next(i)) {
                _plain = [NSMutableString string], _page = [NSMutableString string];
                [self _take:clist_content(i)];
                if ([_page length]) [pages setString:_page];
                else if ([_plain length]) [plains setString:_plain];
            }
            _plain = plain, _page = page;
            [self _addText:plains page:pages];
        } else for (clistiter *i = clist_begin(all); i; i = clist_next(i)) [self _take:clist_content(i)];
        return;
    }
    NSString *type = TypeOf(m), *name = nil, *identifier = nil, *charset = nil;
    BOOL attached = NO, isInline = NO;
    if (m->mm_mime_fields) for (clistiter *i = clist_begin(m->mm_mime_fields->fld_list); i; i = clist_next(i)) {
        struct mailmime_field *f = clist_content(i);
        if (f->fld_type == MAILMIME_FIELD_ID) identifier = S(f->fld_data.fld_id);
        if (f->fld_type != MAILMIME_FIELD_DISPOSITION || !f->fld_data.fld_disposition) continue;
        struct mailmime_disposition *d = f->fld_data.fld_disposition;
        attached = d->dsp_type && d->dsp_type->dsp_type == MAILMIME_DISPOSITION_TYPE_ATTACHMENT;
        isInline = d->dsp_type && d->dsp_type->dsp_type == MAILMIME_DISPOSITION_TYPE_INLINE;
        if (d->dsp_parms) for (clistiter *k = clist_begin(d->dsp_parms); k; k = clist_next(k)) {
            struct mailmime_disposition_parm *p = clist_content(k);
            if (p->pa_type == MAILMIME_DISPOSITION_PARM_FILENAME) name = S(p->pa_data.pa_filename);
            // name*=utf-8''..., of RFC 2231.
            else if (p->pa_type == MAILMIME_DISPOSITION_PARM_PARAMETER && p->pa_data.pa_parameter
                && !strncasecmp(p->pa_data.pa_parameter->pa_name, "filename*", 9)) name = [self _named:p->pa_data.pa_parameter->pa_value after:name];
        }
    }
    if (m->mm_content_type && m->mm_content_type->ct_parameters)
        for (clistiter *i = clist_begin(m->mm_content_type->ct_parameters); i; i = clist_next(i)) {
            struct mailmime_parameter *p = clist_content(i);
            if (!strcasecmp(p->pa_name, "charset")) charset = S(p->pa_value);
            else if (!strcasecmp(p->pa_name, "name") && !name) name = S(p->pa_value);
        }
    if (m->mm_type == MAILMIME_MESSAGE) {
        // One inside another: it is a file, that opens as a message.
        MLPart *part = [MLPart new];
        part.data = [NSData dataWithBytes:m->mm_mime_start length:m->mm_length];
        struct mailmime_data *body = m->mm_body;
        if (body && body->dt_type == MAILMIME_DATA_TEXT) part.data = [NSData dataWithBytes:body->dt_data.dt_text.dt_data length:body->dt_data.dt_text.dt_length];
        NSString *subject = MLDecodedHeader(MLHeaders(part.data)[@"subject"] ?: [NSData data]);
        part.name = [[subject length] ? subject : @"Message" stringByAppendingPathExtension:@"eml"];
        part.type = @"message/rfc822";
        [_parts addObject:part];
        return;
    }
    NSData *data = Contents(m);
    BOOL page = [type isEqualToString:@"text/html"];
    if (!attached && !name && (page || [type isEqualToString:@"text/plain"])) {
        NSString *text = MLStringFromBytes(data, charset);
        [self _addText:page ? @"" : text page:page ? text : @""];
        return;
    }
    MLPart *part = [MLPart new];
    name = MLDecodedHeader([name dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]);
    // Never a path: the name comes from outside.
    name = [[name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"] lastPathComponent];
    while ([name hasPrefix:@"."]) name = [name substringFromIndex:1];
    if (![name length] || [name isEqualToString:@"/"]) name = [@"Attachment" stringByAppendingPathExtension:[[type lastPathComponent] length] < 6 ? [type lastPathComponent] : @"data"];
    part.name = name;
    part.type = type;
    part.data = data;
    part.isInline = isInline || (identifier && !attached);
    part.identifier = [identifier stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"<> "]];
    [_parts addObject:part];
}

- (NSString *)_named:(const char *)value after:(NSString *)before {
    const char *a = strchr(value, '\''), *b = a ? strchr(a + 1, '\'') : NULL;
    NSString *charset = b ? [[NSString alloc] initWithBytes:value length:a - value encoding:NSASCIIStringEncoding] : @"utf-8";
    NSMutableData *bytes = [NSMutableData data];
    for (const char *p = b ? b + 1 : value; *p; p++) {
        unsigned x = (unsigned char)*p;
        if (*p == '%' && sscanf(p + 1, "%2x", &x) == 1 && p[1] && p[2]) p += 2;
        char c = x;
        [bytes appendBytes:&c length:1];
    }
    // In pieces: they come in order.
    return [b ? @"" : before ?: @"" stringByAppendingString:MLStringFromBytes(bytes, charset)];
}

- (void)_addText:(NSString *)text page:(NSString *)page {
    if ([text length]) [_plain appendFormat:@"%@%@", [_plain length] ? @"\n\n" : @"", text];
    if ([page length]) [_page appendFormat:@"%@%@", [_page length] ? @"<hr>" : @"", page];
}

- (instancetype)initWithData:(NSData *)raw {
    if ((self = [super init])) {
        _data = raw;
        _headers = MLHeaders(raw);
        _plain = [NSMutableString string], _page = [NSMutableString string], _parts = [NSMutableArray array];
        size_t at = 0;
        struct mailmime *whole = NULL;
        if (mailmime_parse([raw bytes], [raw length], &at, &whole) == MAILIMF_NO_ERROR && whole) {
            if (whole->mm_type == MAILMIME_MESSAGE && whole->mm_data.mm_message.mm_msg_mime) [self _take:whole->mm_data.mm_message.mm_msg_mime];
            mailmime_free(whole);
        } else {
            NSRange r = [raw rangeOfData:[NSData dataWithBytes:"\r\n\r\n" length:4] options:0 range:NSMakeRange(0, [raw length])];
            if (r.length) [_plain appendString:MLStringFromBytes([raw subdataWithRange:NSMakeRange(NSMaxRange(r), [raw length] - NSMaxRange(r))], nil)];
        }
    }
    return self;
}

- (NSString *)header:(NSString *)name { NSData *raw = _headers[[name lowercaseString]]; return raw ? MLDecodedHeader(raw) : @""; }
- (NSData *)rawHeader:(NSString *)name { return _headers[[name lowercaseString]]; }
- (NSArray *)people:(NSString *)name { return MLAddresses([self rawHeader:name]); }
- (NSString *)from { return [self header:@"from"]; }
- (NSString *)to { return [self header:@"to"]; }
- (NSString *)cc { return [self header:@"cc"]; }
- (NSString *)subject { return [self header:@"subject"]; }
- (NSDate *)date {
    NSTimeInterval when = MLDateOfHeader([self header:@"date"]);
    return when ? [NSDate dateWithTimeIntervalSince1970:when] : nil;
}
- (NSString *)html { return _page; }
- (NSString *)text {
    NSString *text = [_plain stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [[text length] ? _plain : MLTextOfPage(_page) stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
}
@end

// MARK: - The words of a page

NSString *MLTextOfPage(NSString *html) {
    if (![html length]) return @"";
    static NSDictionary *names;
    if (!names) names = @{ @"amp" : @"&", @"lt" : @"<", @"gt" : @">", @"quot" : @"\"", @"apos" : @"'", @"nbsp" : @" ", @"copy" : @"©",
        @"reg" : @"®", @"euro" : @"€", @"hellip" : @"…", @"mdash" : @"—", @"ndash" : @"–", @"laquo" : @"«", @"raquo" : @"»", @"bull" : @"•",
        @"lsquo" : @"‘", @"rsquo" : @"’", @"ldquo" : @"“", @"rdquo" : @"”", @"middot" : @"·", @"zwnj" : @"", @"shy" : @"",
        @"aacute" : @"á", @"eacute" : @"é", @"iacute" : @"í", @"oacute" : @"ó", @"uacute" : @"ú", @"ntilde" : @"ñ", @"uuml" : @"ü",
        @"Aacute" : @"Á", @"Eacute" : @"É", @"Iacute" : @"Í", @"Oacute" : @"Ó", @"Uacute" : @"Ú", @"Ntilde" : @"Ñ", @"iquest" : @"¿", @"iexcl" : @"¡" };
    NSMutableString *out = [NSMutableString string];
    NSScanner *in = [NSScanner scannerWithString:html];
    [in setCharactersToBeSkipped:nil];
    NSCharacterSet *stops = [NSCharacterSet characterSetWithCharactersInString:@"<&"], *blank = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    while (![in isAtEnd]) {
        NSString *piece = nil;
        if ([in scanUpToCharactersFromSet:stops intoString:&piece]) {
            if ([blank characterIsMember:[piece characterAtIndex:0]] && [out length] && ![out hasSuffix:@" "] && ![out hasSuffix:@"\n"]) [out appendString:@" "];
            for (NSString *word in [piece componentsSeparatedByCharactersInSet:blank]) if ([word length]) {
                [out appendString:word];
                [out appendString:@" "];
            }
            // The last word goes with what follows it.
            if ([out hasSuffix:@" "] && ![blank characterIsMember:[piece characterAtIndex:[piece length] - 1]]) [out deleteCharactersInRange:NSMakeRange([out length] - 1, 1)];
        }
        if ([in isAtEnd]) break;
        if ([in scanString:@"&" intoString:NULL]) {
            NSUInteger at = [in scanLocation];
            NSString *name = nil;
            if ([in scanUpToString:@";" intoString:&name] && [name length] < 10 && [in scanString:@";" intoString:NULL]) {
                unsigned code = 0;
                if ([name hasPrefix:@"#x"] || [name hasPrefix:@"#X"]) [[NSScanner scannerWithString:[name substringFromIndex:2]] scanHexInt:&code];
                else if ([name hasPrefix:@"#"]) code = [[name substringFromIndex:1] intValue];
                NSString *is = names[name];
                if (code && code < 0x110000) is = [[NSString alloc] initWithBytes:&(uint32_t){ NSSwapHostIntToLittle(code) } length:4 encoding:NSUTF32LittleEndianStringEncoding];
                [out appendString:is ?: [NSString stringWithFormat:@"&%@;", name]];
            } else { [in setScanLocation:at]; [out appendString:@"&"]; }
            continue;
        }
        [in scanString:@"<" intoString:NULL];
        if ([in scanString:@"!--" intoString:NULL]) { [in scanUpToString:@"-->" intoString:NULL]; [in scanString:@"-->" intoString:NULL]; continue; }
        NSString *mark = nil;
        [in scanUpToString:@">" intoString:&mark];
        [in scanString:@">" intoString:NULL];
        NSString *name = [[[mark componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n"]] firstObject] lowercaseString];
        name = [name stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
        if ([@[ @"style", @"script", @"title", @"head" ] containsObject:name ?: @""] && ![mark hasPrefix:@"/"]) {
            NSString *close = [@"</" stringByAppendingString:name];
            [in scanUpToString:close intoString:NULL];
            [in scanUpToString:@">" intoString:NULL];
            [in scanString:@">" intoString:NULL];
        } else if ([@[ @"br", @"p", @"div", @"tr", @"li", @"h1", @"h2", @"h3", @"h4", @"table", @"ul", @"ol", @"hr", @"blockquote" ] containsObject:name ?: @""]) {
            while ([out hasSuffix:@" "]) [out deleteCharactersInRange:NSMakeRange([out length] - 1, 1)];
            BOOL far = [@[ @"p", @"h1", @"h2", @"h3", @"h4", @"table", @"blockquote" ] containsObject:name];
            if ([name isEqualToString:@"br"]) [out appendString:@"\n"];
            else if ([out length]) while (![out hasSuffix:far ? @"\n\n" : @"\n"]) [out appendString:@"\n"];
            if ([name isEqualToString:@"li"] && ![mark hasPrefix:@"/"]) [out appendString:@"• "];
        } else if (([name isEqualToString:@"td"] || [name isEqualToString:@"th"]) && [out length] && ![out hasSuffix:@" "] && ![out hasSuffix:@"\n"]) [out appendString:@" "];
    }
    NSRange three;
    while ((three = [out rangeOfString:@"\n\n\n"]).length) [out replaceCharactersInRange:three withString:@"\n\n"];
    return [out stringByTrimmingCharactersInSet:blank];
}
