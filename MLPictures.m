// SPDX-License-Identifier: BSD-2-Clause
#import "MLPictures.h"

static NSString *const Kept = @"PictureDomains", *const All = @"PicturesOfAllDomains";

@implementation MLPictures
+ (NSArray *)domains { return [[NSUserDefaults standardUserDefaults] stringArrayForKey:Kept] ?: @[]; }
+ (void)setDomains:(NSArray *)domains {
    [[NSUserDefaults standardUserDefaults] setObject:[[[NSSet setWithArray:domains] allObjects] sortedArrayUsingSelector:@selector(compare:)] forKey:Kept];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (BOOL)areOfAll { return [[NSUserDefaults standardUserDefaults] boolForKey:All]; }
+ (void)setOfAll:(BOOL)all {
    [[NSUserDefaults standardUserDefaults] setBool:all forKey:All];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSString *)domainFrom:(NSString *)words {
    NSString *d = [[words stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    // Also from an address, whole or not.
    NSRange at = [d rangeOfString:@"@" options:NSBackwardsSearch];
    if (at.length) d = [d substringFromIndex:NSMaxRange(at)];
    if ([d hasPrefix:@"*."]) d = [d substringFromIndex:2];
    if ([d hasSuffix:@"."]) d = [d substringToIndex:[d length] - 1];
    NSMutableCharacterSet *good = [NSMutableCharacterSet alphanumericCharacterSet];
    [good addCharactersInString:@"-."];
    if (![d length] || [d rangeOfCharacterFromSet:[good invertedSet]].length) return nil;
    NSArray *parts = [d componentsSeparatedByString:@"."];
    // One alone, like "com", would be half the world.
    return [parts count] > 1 && ![parts containsObject:@""] ? d : nil;
}

+ (NSString *)domainOf:(MLMessage *)message {
    NSArray *from = [message people:@"from"];
    NSString *address = [from count] == 1 ? from[0][@"address"] : nil;
    return [address rangeOfString:@"@"].length ? [self domainFrom:address] : nil;
}

+ (NSString *)domainFor:(NSString *)domain {
    if (!domain) return nil;
    for (NSString *one in [self domains]) if ([domain isEqualToString:one] || [domain hasSuffix:[@"." stringByAppendingString:one]]) return one;
    return nil;
}

+ (BOOL)areShownIn:(MLMessage *)message {
    if (![self areOfAll] && ![self domainFor:[self domainOf:message]]) return NO;
    // The first one is that of the last server; those below could be written by anybody.
    NSString *result = [message header:@"authentication-results"];
    return ![result length] || ![result rangeOfString:@"\\bdmarc\\s*=\\s*fail" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].length;
}
@end

@implementation MLPicturesPanel { NSMutableArray *_domains; }

+ (BOOL)changeDomains {
    MLPicturesPanel *panel = [self new];
    return [NSBundle loadNibNamed:@"PicturesPanel" owner:panel] && [panel _ask];
}

- (BOOL)_ask {
    [window setReleasedWhenClosed:NO];
    _domains = [[MLPictures domains] mutableCopy];
    [allButton setState:[MLPictures areOfAll] ? NSOnState : NSOffState];
    [self _choose:-1];
    [window center];
    [window makeFirstResponder:[domainField isEnabled] ? (id)domainField : allButton];
    NSInteger answer = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    [domainTable setDataSource:nil], [domainTable setDelegate:nil];
    if (answer != NSRunStoppedResponse) return NO;
    [MLPictures setDomains:_domains];
    [MLPictures setOfAll:[allButton state] == NSOnState];
    return YES;
}

- (void)_choose:(NSInteger)i {
    [domainTable reloadData];
    if (i >= 0 && i < (NSInteger)[_domains count]) [domainTable selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO], [domainTable scrollRowToVisible:i];
    else [domainTable deselectAll:nil];
    [self _enable];
}

// With all of them the list does not count, but it is kept.
- (void)_enable {
    BOOL some = [allButton state] != NSOnState;
    for (NSControl *c in @[ domainTable, domainField, addButton ]) [c setEnabled:some];
    [removeButton setEnabled:some && [domainTable selectedRow] >= 0];
}

- (void)chooseAll:(id)sender {
    // What is being written goes first, or it would come back to the field.
    if ([domainField currentEditor]) [window makeFirstResponder:allButton];
    [self _enable];
}

// NO if what is written is not a domain.
- (BOOL)_add {
    NSString *domain = [MLPictures domainFrom:[domainField stringValue]];
    if (!domain) {
        NSRunAlertPanel(@"Pictures", @"Write a domain, like example.com.", @"OK", nil, nil);
        [window makeFirstResponder:domainField];
        return NO;
    }
    if (![_domains containsObject:domain]) [_domains addObject:domain], [_domains sortUsingSelector:@selector(compare:)];
    // What is being written goes first, or it would come back to the field.
    [window makeFirstResponder:domainTable];
    [domainField setStringValue:@""];
    [self _choose:[_domains indexOfObject:domain]];
    [window makeFirstResponder:domainField];
    return YES;
}

- (void)addDomain:(id)sender { [self _add]; }

- (void)removeDomain:(id)sender {
    NSInteger i = [domainTable selectedRow];
    if (i < 0 || i >= (NSInteger)[_domains count]) return;
    [_domains removeObjectAtIndex:i];
    [self _choose:MIN(i, (NSInteger)[_domains count] - 1)];
}

// One that was written and not added is wanted too.
- (void)ok:(id)sender { if ([allButton state] == NSOnState || ![[domainField stringValue] length] || [self _add]) [NSApp stopModal]; }
- (void)cancel:(id)sender { [NSApp abortModal]; }

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [_domains count]; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)i { return _domains[i]; }
- (void)tableViewSelectionDidChange:(NSNotification *)notification { [self _enable]; }
@end
