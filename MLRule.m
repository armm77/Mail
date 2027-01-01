// SPDX-License-Identifier: BSD-2-Clause
#import "MLRule.h"
#import "MLText.h"

static NSString *Trimmed(NSString *s) { return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }

// Capitals and accents do not matter. Not with the options of rangeOfString:, that in GNUstep do not find them.
static NSString *Plain(NSString *s) {
    static NSCharacterSet *accents;
    if (!accents) accents = [NSCharacterSet characterSetWithRange:NSMakeRange(0x300, 0x70)];
    return [[[[s lowercaseString] decomposedStringWithCanonicalMapping] componentsSeparatedByCharactersInSet:accents] componentsJoinedByString:@""];
}

@implementation MLLetter
static NSArray *People(NSData *raw) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *who in raw ? MLAddresses(raw) : @[]) {
        NSString *name = who[@"name"] ?: @"", *address = who[@"address"] ?: @"";
        if ([address length]) [all addObject:address];
        if ([name length]) [all addObject:name], [all addObject:[NSString stringWithFormat:@"%@ <%@>", name, address]];
    }
    return all;
}
- (instancetype)initWithHeaders:(NSData *)raw {
    if ((self = [super init])) {
        NSDictionary *h = MLHeaders(raw);
        _from = People(h[@"from"]), _to = [People(h[@"to"]) arrayByAddingObjectsFromArray:People(h[@"cc"])];
        _subject = @[ h[@"subject"] ? Trimmed(MLDecodedHeader(h[@"subject"])) : @"" ];
    }
    return self;
}
@end

@implementation MLRule
static NSString *const Wheres[] = { @"From", @"To", @"Subject" }, *const Hows[] = { @"Contains", @"DoesNotContain", @"Is", @"Begins" };

// The preferences can be written by hand: nothing of them is taken for granted.
- (instancetype)initWithDictionary:(NSDictionary *)saved {
    if ((self = [super init])) {
        if (![saved isKindOfClass:[NSDictionary class]]) saved = @{};
        NSString *(^text)(NSString *) = ^NSString *(NSString *key) { return [saved[key] isKindOfClass:[NSString class]] ? saved[key] : @""; };
        BOOL (^on)(NSString *) = ^BOOL(NSString *key) { return [saved[key] respondsToSelector:@selector(boolValue)] && [saved[key] boolValue]; };
        BOOL known = ![saved count];
        for (int i = 0; i < 3; i++) if ([text(@"Where") isEqualToString:Wheres[i]]) _where = i, known = YES;
        BOOL good = ![saved count];
        for (int i = 0; i < 4; i++) if ([text(@"How") isEqualToString:Hows[i]]) _how = i, good = YES;
        // One that is not understood does nothing.
        _words = known && good ? [text(@"Words") copy] : @"";
        _to = [text(@"MoveTo") copy], _marksRead = on(@"MarkRead"), _flags = on(@"Flag");
    }
    return self;
}
- (instancetype)init { return [self initWithDictionary:@{}]; }
- (NSDictionary *)dictionary {
    return @{ @"Where" : Wheres[_where], @"How" : Hows[_how], @"Words" : _words ?: @"", @"MoveTo" : _to ?: @"", @"MarkRead" : @(_marksRead), @"Flag" : @(_flags) };
}
- (id)copyWithZone:(NSZone *)zone { return [[MLRule alloc] initWithDictionary:self.dictionary]; }

- (BOOL)isWhole { return [Trimmed(_words ?: @"") length] && ([_to length] || _marksRead || _flags); }

- (BOOL)fits:(MLLetter *)letter {
    if (!self.isWhole) return NO;
    NSString *words = Plain(Trimmed(_words));
    for (NSString *one in _where == MLRuleFrom ? letter.from : _where == MLRuleTo ? letter.to : letter.subject) {
        NSString *said = Plain(one);
        NSRange r = [said rangeOfString:words options:NSLiteralSearch];
        if (!r.length) continue;
        if (_how == MLRuleHas) return YES;
        if (_how == MLRuleHasNot) return NO;
        if (!r.location && (_how == MLRuleBegins || NSMaxRange(r) == [said length])) return YES;
    }
    return _how == MLRuleHasNot;
}
@end
