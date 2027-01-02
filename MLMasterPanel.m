// SPDX-License-Identifier: BSD-2-Clause
#import "MLMasterPanel.h"

@implementation MLMasterPanel { MLPasswords *_passwords; }

+ (BOOL)unlock:(MLPasswords *)passwords {
    MLMasterPanel *panel = [self new];
    panel->_passwords = passwords;
    return [NSBundle loadNibNamed:@"UnlockPanel" owner:panel] && [panel _askAt:panel->masterField];
}

+ (void)change:(MLPasswords *)passwords {
    MLMasterPanel *panel = [self new];
    panel->_passwords = passwords;
    if (![NSBundle loadNibNamed:@"MasterPanel" owner:panel]) return;
    BOOL has = passwords.hasMaster;
    [panel->masterField setEnabled:has], [panel->removeButton setEnabled:has];
    [panel _askAt:has ? panel->masterField : panel->newField];
}

- (BOOL)_askAt:(NSTextField *)field {
    [window setReleasedWhenClosed:NO];
    [window center];
    [window makeFirstResponder:field];
    NSInteger answer = [NSApp runModalForWindow:window];
    [window orderOut:nil];
    for (NSTextField *f in [self _fields]) [f setStringValue:@""];
    return answer == NSRunStoppedResponse;
}

- (NSArray *)_fields { return newField ? @[ masterField, newField, againField ] : @[ masterField ]; }

- (void)_say:(NSString *)what at:(NSTextField *)field {
    NSRunAlertPanel(@"Master Password", @"%@", @"OK", nil, nil, what);
    [field setStringValue:@""];
    [window makeFirstResponder:field];
}

- (BOOL)_isRight {
    if ([_passwords isMaster:[masterField stringValue]]) return YES;
    [self _say:@"It is not that one." at:masterField];
    return NO;
}

- (void)ok:(id)sender {
    // What is being written counts.
    [window makeFirstResponder:nil];
    if (!newField) { if ([self _isRight]) [NSApp stopModal]; return; }
    if (_passwords.hasMaster && ![self _isRight]) return;
    NSString *new = [newField stringValue];
    if ([new length] < 8) { [againField setStringValue:@""]; [self _say:@"It needs at least eight letters. Several words together are better than one." at:newField]; return; }
    if (![new isEqualToString:[againField stringValue]]) { [self _say:@"The two are not the same." at:againField]; return; }
    if (![_passwords setMaster:new]) { [self _say:@"It could not be kept, and nothing changed." at:newField]; return; }
    [NSApp stopModal];
}

- (void)removeMaster:(id)sender {
    [window makeFirstResponder:nil];
    if (![self _isRight]) return;
    if (NSRunAlertPanel(@"Master Password", @"Without it, the passwords of your accounts are kept as they are, and any program of yours can read them.", @"Cancel", @"Remove", nil) != NSAlertAlternateReturn) return;
    if (![_passwords setMaster:nil]) { [self _say:@"It could not be removed, and nothing changed." at:masterField]; return; }
    [NSApp stopModal];
}

- (void)forget:(id)sender {
    if (NSRunAlertPanel(@"Master Password", @"Nobody can find it out. The passwords of your accounts that are kept here will be deleted, and Mail will ask you for each one again. Your mail stays as it is.",
        @"Cancel", @"Delete Them", nil) != NSAlertAlternateReturn) return;
    if (![_passwords forgetAll]) { [self _say:@"They could not be deleted." at:masterField]; return; }
    [NSApp stopModal];
}

- (void)cancel:(id)sender { [NSApp abortModal]; }
@end
