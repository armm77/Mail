// SPDX-License-Identifier: BSD-2-Clause
#import "MLAccountPanel.h"

@implementation MLAccountPanel {
    MLAccount *_known;
    BOOL _changes, _ownOut;
}

+ (MLAccount *)accountFrom:(MLAccount *)account password:(NSString **)password keep:(BOOL *)keep {
    MLAccountPanel *panel = [self new];
    return [panel _askFor:account password:password keep:keep];
}

+ (BOOL)changeAccount:(MLAccount *)account password:(NSString **)password keep:(BOOL *)keep {
    MLAccountPanel *panel = [self new];
    panel->_changes = YES;
    return [panel _askFor:account password:password keep:keep] != nil;
}

- (MLAccount *)_askFor:(MLAccount *)account password:(NSString **)password keep:(BOOL *)keep {
    _known = account;
    if (![NSBundle loadNibNamed:@"AccountPanel" owner:self]) return nil;
    [window setReleasedWhenClosed:NO];
    if (account) {
        [window setTitle:_changes ? @"Change Account" : @"Mail Password"], [okButton setTitle:@"OK"];
        [providerPopUp selectItemWithTitle:[account.host isEqualToString:@"imap.gmail.com"] ? @"Gmail" : [account.host isEqualToString:@"imap.mail.me.com"] ? @"iCloud" : @"Other"];
        [providerPopUp setEnabled:NO];
        [addressField setStringValue:account.address ?: @""];
        [hostField setStringValue:account.host ?: @""], [portField setIntValue:account.port], [userField setStringValue:account.user ?: @""];
        [nameField setStringValue:account.fullName ?: @""], [outHostField setStringValue:account.outHost ?: @""], [outPortField setIntValue:account.outPort];
        NSArray *fixed = @[ addressField, hostField, portField, userField ];
        if (!_changes) fixed = [fixed arrayByAddingObjectsFromArray:@[ nameField, outHostField, outPortField ]];
        else [rememberButton setState:*keep ? NSOnState : NSOffState];
        for (NSTextField *f in fixed) [f setEditable:NO], [f setTextColor:[NSColor darkGrayColor]];
        [window setInitialFirstResponder:passwordField];
        [self _note];
    } else [nameField setStringValue:MLOwnName()], [self chooseProvider:nil];
    [window center];
    [window makeFirstResponder:_changes ? nameField : account ? passwordField : addressField];
    NSInteger answer = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    if (answer != NSRunStoppedResponse) return nil;
    *password = [passwordField stringValue];
    // Google shows it in groups of four letters: the blanks are not part of it.
    if (![[providerPopUp titleOfSelectedItem] isEqualToString:@"Other"]) *password = [*password stringByReplacingOccurrencesOfString:@" " withString:@""];
    *keep = [rememberButton state] == NSOnState;
    if (_changes) {
        // The print was of the other server.
        NSString *host = [[self _clean:outHostField] lowercaseString];
        if (![host isEqualToString:account.outHost]) account.outTrusted = nil;
        account.outHost = host, account.outPort = [outPortField intValue], account.fullName = [self _clean:nameField];
    }
    if (account) return account;
    MLAccount *new = [[MLAccount alloc] initWithDictionary:@{}];
    new.address = new.name = [self _clean:addressField], new.host = [[self _clean:hostField] lowercaseString], new.port = [portField intValue], new.user = [self _clean:userField];
    new.fullName = [self _clean:nameField], new.outHost = [[self _clean:outHostField] lowercaseString], new.outPort = [outPortField intValue];
    return new;
}

- (NSString *)_clean:(NSTextField *)field { return [[field stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }

- (void)_note {
    BOOL other = [[providerPopUp titleOfSelectedItem] isEqualToString:@"Other"];
    [noteText setStringValue:other ? @"The connection is always encrypted. To send, the port is usually 465 or 587."
        : [NSString stringWithFormat:@"%@ asks for an app password, that is made in the page of your account. Your usual password does not work here.", [providerPopUp titleOfSelectedItem]]];
}

- (void)chooseProvider:(id)sender {
    NSString *who = [providerPopUp titleOfSelectedItem];
    BOOL other = [who isEqualToString:@"Other"];
    if (!other || sender) [hostField setStringValue:[who isEqualToString:@"Gmail"] ? @"imap.gmail.com" : [who isEqualToString:@"iCloud"] ? @"imap.mail.me.com" : @""];
    [outHostField setStringValue:[who isEqualToString:@"Gmail"] ? @"smtp.gmail.com" : [who isEqualToString:@"iCloud"] ? @"smtp.mail.me.com" : @""];
    [portField setIntValue:993], [outPortField setIntValue:[who isEqualToString:@"iCloud"] ? 587 : 465];
    _ownOut = NO;
    for (NSTextField *f in @[ hostField, portField, userField, outHostField, outPortField ]) [f setEditable:other], [f setTextColor:other ? [NSColor blackColor] : [NSColor darkGrayColor]];
    [self _note];
    [self controlTextDidChange:nil];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    if (_known) return;
    id field = [notification object];
    if (!field || field == addressField) [userField setStringValue:[self _clean:addressField]];
    if (field == outHostField) _ownOut = [[self _clean:outHostField] length] > 0;
    // Most call them alike.
    NSString *host = [self _clean:hostField];
    if (field == hostField && !_ownOut) [outHostField setStringValue:[host hasPrefix:@"imap."] ? [@"smtp." stringByAppendingString:[host substringFromIndex:5]] : host];
}

- (void)ok:(id)sender {
    // What is being written counts.
    [window makeFirstResponder:nil];
    NSTextField *empty = nil;
    for (NSTextField *f in _changes ? @[ outHostField ] : @[ outHostField, userField, hostField, passwordField, addressField ]) if (![[self _clean:f] length]) empty = f;
    if (empty) { NSBeep(); [window makeFirstResponder:empty]; return; }
    for (NSTextField *f in @[ portField, outPortField ]) if ([f intValue] < 1 || [f intValue] > 65535) { NSBeep(); [window makeFirstResponder:f]; return; }
    [NSApp stopModal];
}
- (void)cancel:(id)sender { [NSApp abortModal]; }
@end
