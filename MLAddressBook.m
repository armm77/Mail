// SPDX-License-Identifier: BSD-2-Clause
#import "MLAddressBook.h"
#import "MLDraft.h"
#include <sys/stat.h>

static NSString *const Learns = @"KeepReceivers";

// The same letter with an accent, without it, large or small.
static NSString *Plain(NSString *s) {
    NSString *wide = [[s ?: @"" decomposedStringWithCanonicalMapping] lowercaseString];
    NSMutableString *all = [NSMutableString string];
    for (NSUInteger i = 0; i < [wide length]; i++) {
        unichar c = [wide characterAtIndex:i];
        if (c < 0x300 || c > 0x36f) [all appendFormat:@"%C", c];
    }
    return all;
}

static NSArray *ByName(NSArray *people) {
    return [people sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSString *x = [a[@"name"] length] ? a[@"name"] : a[@"address"], *y = [b[@"name"] length] ? b[@"name"] : b[@"address"];
        NSComparisonResult r = [Plain(x) compare:Plain(y)];
        return r ?: [a[@"address"] compare:b[@"address"]];
    }];
}

@implementation MLAddressBook {
    NSString *_file;
    // The address in small letters -> name, address, count and date.
    NSMutableDictionary *_all;
    NSMutableSet *_known;
}

+ (MLAddressBook *)shared {
    static MLAddressBook *one;
    if (!one) one = [[self alloc] initWithFile:[[NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject] stringByAppendingPathComponent:@"Mail/Addresses"]];
    return one;
}

+ (BOOL)learns { id kept = [[NSUserDefaults standardUserDefaults] objectForKey:Learns]; return !kept || [kept boolValue]; }
+ (void)setLearns:(BOOL)learns { [[NSUserDefaults standardUserDefaults] setBool:learns forKey:Learns]; [[NSUserDefaults standardUserDefaults] synchronize]; }

- (instancetype)initWithFile:(NSString *)file {
    if ((self = [super init])) {
        _file = [file copy], _all = [NSMutableDictionary dictionary], _known = [NSMutableSet set];
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:file];
        if ([saved[@"Known"] isKindOfClass:[NSArray class]]) [_known addObjectsFromArray:saved[@"Known"]];
        if ([saved[@"People"] isKindOfClass:[NSArray class]]) for (NSDictionary *one in saved[@"People"]) if ([one isKindOfClass:[NSDictionary class]])
            [self _put:one count:[one[@"count"] respondsToSelector:@selector(intValue)] ? [one[@"count"] intValue] : 0
                date:[one[@"date"] respondsToSelector:@selector(doubleValue)] ? [one[@"date"] doubleValue] : 0 name:YES];
    }
    return self;
}

// NO if it has no good address.
- (BOOL)_put:(NSDictionary *)person count:(int)count date:(double)date name:(BOOL)renames {
    NSString *address = person[@"address"], *name = person[@"name"];
    if (![address isKindOfClass:[NSString class]] || !MLIsAddress(address)) return NO;
    name = [name isKindOfClass:[NSString class]] ? [[[name componentsSeparatedByCharactersInSet:[NSCharacterSet controlCharacterSet]] componentsJoinedByString:@" "]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] : @"";
    // Some programs put the address as a name.
    if ([name rangeOfString:@"@"].length) name = @"";
    NSDictionary *old = _all[[address lowercaseString]];
    if (old && !renames && [old[@"name"] length]) name = old[@"name"];
    _all[[address lowercaseString]] = @{ @"name" : name, @"address" : old && !renames ? old[@"address"] : address,
        @"count" : @([old[@"count"] intValue] + count), @"date" : @(MAX([old[@"date"] doubleValue], date)) };
    return YES;
}

- (void)_save {
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:@{ @"People" : ByName([_all allValues]), @"Known" : [[_known allObjects] sortedArrayUsingSelector:@selector(compare:)] }
        format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL];
    mode_t before = umask(077);
    if (![data writeToFile:_file atomically:YES]) NSLog(@"%@ could not be written.", _file);
    umask(before);
    chmod([_file fileSystemRepresentation], 0600);
}

- (NSArray *)people { return ByName([_all allValues]); }
- (void)setPeople:(NSArray *)people {
    NSDictionary *old = _all;
    _all = [NSMutableDictionary dictionary];
    for (NSDictionary *one in people) {
        NSDictionary *was = old[[one[@"address"] lowercaseString]];
        [self _put:one count:[was[@"count"] intValue] date:[was[@"date"] doubleValue] name:YES];
    }
    [self _save];
}

- (BOOL)has:(NSString *)address { return address && _all[[address lowercaseString]]; }
- (void)add:(NSDictionary *)person { if ([self _put:person count:0 date:0 name:YES]) [self _save]; }

- (void)wroteTo:(NSArray *)people {
    double now = [[NSDate date] timeIntervalSince1970];
    BOOL some = NO;
    for (NSDictionary *one in people) some |= [self _put:one count:1 date:one[@"date"] ? MIN([one[@"date"] doubleValue], now) : now name:NO];
    if (some) [self _save];
}

- (BOOL)knows:(NSString *)account { return [_known containsObject:account]; }
- (void)setKnows:(BOOL)knows account:(NSString *)account {
    if (knows == [self knows:account]) return;
    if (knows) [_known addObject:account]; else [_known removeObject:account];
    [self _save];
}

- (NSArray *)peopleFor:(NSString *)words most:(NSUInteger)most {
    static NSCharacterSet *edges;
    if (!edges) edges = [NSCharacterSet characterSetWithCharactersInString:@" \t.,-_+@'\"()<>"];
    NSMutableArray *asked = [NSMutableArray array], *good = [NSMutableArray array];
    for (NSString *w in [Plain(words) componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\"<>"]]) if ([w length]) [asked addObject:w];
    if (![asked count]) return good;
    for (NSDictionary *one in [_all allValues]) {
        NSString *name = Plain(one[@"name"]), *address = Plain(one[@"address"]);
        NSArray *pieces = [[name stringByAppendingFormat:@" %@", address] componentsSeparatedByCharactersInSet:edges];
        BOOL fits = YES;
        for (NSString *w in asked) {
            BOOL has = [address hasPrefix:w] || [name rangeOfString:[@" " stringByAppendingString:w]].length || [name hasPrefix:w];
            for (NSString *p in pieces) has = has || [p hasPrefix:w];
            if (!has) { fits = NO; break; }
        }
        if (fits) [good addObject:one];
    }
    [good sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"count"] compare:a[@"count"]] ?: [b[@"date"] compare:a[@"date"]] ?: [a[@"address"] compare:b[@"address"]];
    }];
    return [good count] > most ? [good subarrayWithRange:NSMakeRange(0, most)] : good;
}
@end

@implementation MLAddressPanel { NSMutableArray *_people; }

+ (void)change:(MLAddressBook *)book {
    MLAddressPanel *panel = [self new];
    if ([NSBundle loadNibNamed:@"AddressPanel" owner:panel]) [panel _ask:book];
}

- (void)_ask:(MLAddressBook *)book {
    [window setReleasedWhenClosed:NO];
    _people = [book.people mutableCopy];
    [learnButton setState:[MLAddressBook learns] ? NSOnState : NSOffState];
    [self _choose:-1];
    [window center];
    [window makeFirstResponder:nameField];
    NSInteger answer = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    [peopleTable setDataSource:nil], [peopleTable setDelegate:nil];
    if (answer != NSRunStoppedResponse) return;
    book.people = _people;
    [MLAddressBook setLearns:[learnButton state] == NSOnState];
}

- (void)_choose:(NSInteger)i {
    [peopleTable reloadData];
    if (i >= 0 && i < (NSInteger)[_people count]) [peopleTable selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO], [peopleTable scrollRowToVisible:i];
    else [peopleTable deselectAll:nil];
    [removeButton setEnabled:[peopleTable selectedRow] >= 0];
}

- (void)_write:(NSDictionary *)person { [nameField setStringValue:person[@"name"] ?: @""], [addressField setStringValue:person[@"address"] ?: @""]; }
static NSString *Words(NSTextField *field) { return [[field stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; }

// With an address that is there already it changes its name. NO if it is not an address.
- (BOOL)_add {
    // What is being written goes first, or it would come back to the field.
    [window makeFirstResponder:peopleTable];
    NSString *address = Words(addressField);
    if (!MLIsAddress(address)) {
        NSRunAlertPanel(@"Addresses", @"Write an address, like name@example.com.", @"OK", nil, nil);
        [window makeFirstResponder:addressField];
        return NO;
    }
    for (NSDictionary *one in [_people copy]) if ([one[@"address"] caseInsensitiveCompare:address] == NSOrderedSame) [_people removeObject:one];
    NSDictionary *new = @{ @"name" : Words(nameField), @"address" : address };
    [_people addObject:new];
    _people = [ByName(_people) mutableCopy];
    [self _choose:[_people indexOfObjectIdenticalTo:new]];
    [self _write:nil];
    [window makeFirstResponder:nameField];
    return YES;
}
- (void)addPerson:(id)sender { [self _add]; }

- (void)removePerson:(id)sender {
    NSInteger i = [peopleTable selectedRow];
    if (i < 0 || i >= (NSInteger)[_people count]) return;
    [window makeFirstResponder:peopleTable];
    [_people removeObjectAtIndex:i];
    [self _write:nil];
    [self _choose:-1];
}

// One that was written and not added is wanted too.
- (void)ok:(id)sender {
    [window makeFirstResponder:peopleTable];
    BOOL same = NO;
    for (NSDictionary *one in _people) same |= [one[@"address"] isEqualToString:Words(addressField)] && [one[@"name"] isEqualToString:Words(nameField)];
    if (same || (![Words(addressField) length] && ![Words(nameField) length]) || [self _add]) [NSApp stopModal];
}
- (void)cancel:(id)sender { [NSApp abortModal]; }

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [_people count]; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)i { return _people[i][[column identifier]]; }
// It is shown below, to change its name.
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    NSInteger i = [peopleTable selectedRow];
    [removeButton setEnabled:i >= 0];
    if (i >= 0 && i < (NSInteger)[_people count]) [self _write:_people[i]];
}
@end
