// SPDX-License-Identifier: BSD-2-Clause
#import "MLRulesPanel.h"
#import "MLMovePanel.h"
#import "MLRule.h"
#import "MLText.h"

@implementation MLRulesPanel {
    NSArray *_servers;
    // For each account its rules, as they are being written.
    NSMutableArray *_all;
    // The paths of the mailboxes of the menu; the first is empty.
    NSArray *_paths;
    NSString *_address;
    NSInteger _shown;
    BOOL _filling;
}

+ (BOOL)changeRulesOf:(NSArray *)servers first:(MLServer *)server from:(NSString *)address {
    MLRulesPanel *panel = [self new];
    panel->_servers = [servers copy], panel->_address = [address copy];
    if (![servers count] || ![NSBundle loadNibNamed:@"RulesPanel" owner:panel]) return NO;
    NSUInteger i = [servers indexOfObjectIdenticalTo:server];
    return [panel _askFrom:i == NSNotFound ? 0 : i];
}

- (BOOL)_askFrom:(NSInteger)first {
    [window setReleasedWhenClosed:NO];
    _all = [NSMutableArray array];
    [accountPopUp removeAllItems];
    for (MLServer *s in _servers) {
        [_all addObject:[[NSMutableArray alloc] initWithArray:s.account.rules ?: @[] copyItems:YES]];
        [[accountPopUp menu] addItemWithTitle:s.account.name ?: @"" action:NULL keyEquivalent:@""];
    }
    for (NSPopUpButton *p in @[ accountPopUp, wherePopUp, howPopUp, mailboxPopUp ]) [[p cell] setAltersStateOfSelectedItem:NO];
    [accountPopUp selectItemAtIndex:first], [accountPopUp synchronizeTitleAndSelectedItem];
    [self _showAccount:first];
    [window center];
    [window makeFirstResponder:ruleTable];
    NSInteger answer = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    [ruleTable setDataSource:nil], [ruleTable setDelegate:nil], [wordsField setDelegate:nil];
    if (answer != NSRunStoppedResponse) return NO;
    [_servers enumerateObjectsUsingBlock:^(MLServer *s, NSUInteger i, BOOL *stop) { s.account.rules = self->_all[i]; }];
    return YES;
}

- (NSMutableArray *)_rules { return _all[_shown]; }
- (MLRule *)_rule { NSInteger i = [ruleTable selectedRow]; return i >= 0 && i < (NSInteger)[self._rules count] ? self._rules[i] : nil; }

- (void)_showAccount:(NSInteger)i {
    _shown = i;
    NSMutableArray *paths = [NSMutableArray arrayWithObject:@""];
    [mailboxPopUp removeAllItems];
    [[mailboxPopUp menu] addItemWithTitle:@"Leave It in the Inbox" action:NULL keyEquivalent:@""];
    for (MLMailbox *box in [((MLServer *)_servers[i]).store mailboxes]) {
        if (!MLMailboxTakes(box, @"INBOX") || [box.use isEqualToString:@"inbox"]) continue;
        [paths addObject:box.path];
        [[mailboxPopUp menu] addItemWithTitle:MLTitleOfMailbox(box) action:NULL keyEquivalent:@""];
    }
    // One that is not in the server any more is still seen, to be able to change it.
    for (MLRule *rule in self._rules) if (![paths containsObject:rule.to]) {
        [paths addObject:rule.to];
        [[mailboxPopUp menu] addItemWithTitle:[NSString stringWithFormat:@"%@ (not there)", MLMailboxName(rule.to)] action:NULL keyEquivalent:@""];
    }
    _paths = paths;
    [self _choose:0];
}

- (void)_choose:(NSInteger)i {
    _filling = YES;
    [ruleTable reloadData];
    if (i >= 0 && i < (NSInteger)[self._rules count]) [ruleTable selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO], [ruleTable scrollRowToVisible:i];
    else [ruleTable deselectAll:nil];
    _filling = NO;
    [self _showRule];
}

- (void)_showRule {
    MLRule *rule = [self _rule];
    NSInteger i = [ruleTable selectedRow];
    // What is being written goes first, or it would come back to the field.
    if ([wordsField currentEditor]) [window makeFirstResponder:ruleTable];
    [wordsField setStringValue:rule.words ?: @""];
    [wherePopUp selectItemAtIndex:rule.where], [howPopUp selectItemAtIndex:rule.how], [mailboxPopUp selectItemAtIndex:rule ? [_paths indexOfObject:rule.to] : 0];
    for (NSPopUpButton *p in @[ wherePopUp, howPopUp, mailboxPopUp ]) [p synchronizeTitleAndSelectedItem];
    [readButton setState:rule.marksRead], [flagButton setState:rule.flags];
    for (NSControl *c in @[ wordsField, wherePopUp, howPopUp, mailboxPopUp, readButton, flagButton, removeButton ]) [c setEnabled:rule != nil];
    [upButton setEnabled:rule && i > 0], [downButton setEnabled:rule && i + 1 < (NSInteger)[self._rules count]];
}

- (void)chooseAccount:(id)sender {
    NSInteger i = [accountPopUp indexOfSelectedItem];
    if (i >= 0 && i != _shown) [self _showAccount:i];
}

- (void)addRule:(id)sender {
    MLRule *rule = [MLRule new];
    rule.words = _address ?: @"";
    [self._rules addObject:rule];
    [self _choose:[self._rules count] - 1];
    [window makeFirstResponder:wordsField];
}

- (void)removeRule:(id)sender {
    NSInteger i = [ruleTable selectedRow];
    if (![self _rule]) return;
    [self._rules removeObjectAtIndex:i];
    [self _choose:MIN(i, (NSInteger)[self._rules count] - 1)];
}

- (void)_moveBy:(NSInteger)by {
    NSInteger i = [ruleTable selectedRow];
    if (![self _rule] || i + by < 0 || i + by >= (NSInteger)[self._rules count]) return;
    [self._rules exchangeObjectAtIndex:i withObjectAtIndex:i + by];
    [self _choose:i + by];
}
- (void)moveUp:(id)sender { [self _moveBy:-1]; }
- (void)moveDown:(id)sender { [self _moveBy:1]; }

- (void)changeRule:(id)sender {
    MLRule *rule = [self _rule];
    if (!rule) return;
    rule.words = [wordsField stringValue];
    rule.where = MAX(0, [wherePopUp indexOfSelectedItem]), rule.how = MAX(0, [howPopUp indexOfSelectedItem]);
    rule.to = _paths[MAX(0, [mailboxPopUp indexOfSelectedItem])];
    rule.marksRead = [readButton state] == NSOnState, rule.flags = [flagButton state] == NSOnState;
    [ruleTable setNeedsDisplay:YES];
}
- (void)controlTextDidChange:(NSNotification *)notification { [self changeRule:nil]; }

- (void)ok:(id)sender {
    for (NSUInteger a = 0; a < [_all count]; a++) for (NSUInteger i = 0; i < [_all[a] count]; i++) {
        MLRule *rule = _all[a][i];
        if (rule.isWhole) continue;
        if (a != (NSUInteger)_shown) [accountPopUp selectItemAtIndex:a], [accountPopUp synchronizeTitleAndSelectedItem], [self _showAccount:a];
        [self _choose:i];
        BOOL empty = ![[rule.words stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length];
        NSRunAlertPanel(@"Rules", empty ? @"Write what this rule looks for, or remove it." : @"Say what this rule does with the message, or remove it.", @"OK", nil, nil);
        [window makeFirstResponder:empty ? (id)wordsField : ruleTable];
        return;
    }
    [NSApp stopModal];
}
- (void)cancel:(id)sender { [NSApp abortModal]; }

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _all ? [self._rules count] : 0; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)i {
    MLRule *rule = self._rules[i];
    if ([[column identifier] isEqualToString:@"messages"])
        return [NSString stringWithFormat:@"%@ %@ “%@”", [wherePopUp itemTitleAtIndex:rule.where], [howPopUp itemTitleAtIndex:rule.how], rule.words];
    NSMutableArray *does = [NSMutableArray array];
    if ([rule.to length]) [does addObject:[[mailboxPopUp itemTitleAtIndex:[_paths indexOfObject:rule.to]] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    if (rule.marksRead) [does addObject:@"Read"];
    if (rule.flags) [does addObject:@"Flag"];
    return [does componentsJoinedByString:@", "];
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification { if (!_filling) [self _showRule]; }
@end
