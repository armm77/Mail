// SPDX-License-Identifier: BSD-2-Clause
#import "MLSignaturePanel.h"

@implementation MLSignaturePanel {
    NSArray *_accounts;
    // As they are being written, in the same order.
    NSMutableArray *_words;
    NSInteger _shown;
}

+ (BOOL)changeSignaturesOf:(NSArray *)accounts first:(MLAccount *)account {
    MLSignaturePanel *panel = [self new];
    panel->_accounts = [accounts copy];
    if (![accounts count] || ![NSBundle loadNibNamed:@"SignaturePanel" owner:panel]) return NO;
    NSUInteger i = [accounts indexOfObjectIdenticalTo:account];
    return [panel _askFrom:i == NSNotFound ? 0 : i];
}

- (BOOL)_askFrom:(NSInteger)first {
    [window setReleasedWhenClosed:NO];
    _words = [NSMutableArray array];
    [accountPopUp removeAllItems];
    for (MLAccount *a in _accounts) {
        [_words addObject:a.signature ?: @""];
        // Two accounts may have the same name, and with addItemWithTitle: only one would be seen.
        [[accountPopUp menu] addItemWithTitle:a.name ?: @"" action:NULL keyEquivalent:@""];
    }
    [[accountPopUp cell] setAltersStateOfSelectedItem:NO];
    [accountPopUp selectItemAtIndex:first], [accountPopUp synchronizeTitleAndSelectedItem];
    [textView setFont:[NSFont userFontOfSize:12]];
    [textView setAllowsUndo:YES];
    [self _show:first];
    [window center];
    [window makeFirstResponder:textView];
    NSInteger answer = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    if (answer != NSRunStoppedResponse) return NO;
    _words[_shown] = [[textView string] copy];
    [_accounts enumerateObjectsUsingBlock:^(MLAccount *a, NSUInteger i, BOOL *stop) { a.signature = MLCleanSignature(self->_words[i]); }];
    return YES;
}

- (void)_show:(NSInteger)i {
    _shown = i;
    [textView setString:_words[i]];
    [textView setSelectedRange:NSMakeRange([_words[i] length], 0)];
    // What could be undone was of the other one.
    [[textView undoManager] removeAllActions];
}

- (void)chooseAccount:(id)sender {
    NSInteger i = [accountPopUp indexOfSelectedItem];
    if (i < 0 || i == _shown) return;
    _words[_shown] = [[textView string] copy];
    [self _show:i];
    [window makeFirstResponder:textView];
}

- (void)ok:(id)sender { [NSApp stopModal]; }
- (void)cancel:(id)sender { [NSApp abortModal]; }
@end
