// SPDX-License-Identifier: BSD-2-Clause
#import "MLCompose.h"
#import "MLSender.h"
#import "MLCompleter.h"
#include <time.h>

@implementation MLCompose {
    __weak id<MLComposeOwner> _owner;
    NSArray *_servers;
    NSMutableArray *_parts;
    NSString *_answers, *_before, *_file;
    // As it was when it was opened or kept.
    NSArray *_kept;
    BOOL _sending, _done;
    // The signature that is in the text, and the words of the other message, that go after it.
    NSString *_signature, *_quote;
    MLCompleter *_completer;
}

// The line of two dashes and a blank is how the programs of mail know where it begins.
static NSString *Signed(NSString *signature) { return [signature length] ? [@"\n\n-- \n" stringByAppendingString:signature] : @""; }

// Whole, and that no more letters follow it.
static NSRange Find(NSString *text, NSString *signature) {
    if (![signature length]) return NSMakeRange(NSNotFound, 0);
    NSString *whole = [@"-- \n" stringByAppendingString:signature];
    for (NSRange in = NSMakeRange(0, [text length]);;) {
        NSRange r = [text rangeOfString:whole options:NSLiteralSearch range:in];
        if (!r.length) return NSMakeRange(NSNotFound, 0);
        NSUInteger end = NSMaxRange(r);
        if ((!r.location || [text characterAtIndex:r.location - 1] == '\n') && (end == [text length] || [text characterAtIndex:end] == '\n')) return r;
        in = NSMakeRange(r.location + 1, [text length] - r.location - 1);
    }
}

- (instancetype)initWithDraft:(MLDraft *)draft server:(MLServer *)server file:(NSString *)file signs:(BOOL)signs owner:(id<MLComposeOwner>)owner {
    if ((self = [super init])) {
        _owner = owner, _file = [file copy], _answers = draft.answers, _before = draft.before;
        _servers = [owner.servers copy], _parts = [NSMutableArray arrayWithArray:draft.parts ?: @[]];
        if (![NSBundle loadNibNamed:@"ComposeWindow" owner:self]) return nil;
        [window setReleasedWhenClosed:NO];
        [fromPopUp removeAllItems];
        for (MLServer *s in _servers) [[fromPopUp menu] addItemWithTitle:MLPerson(s.account.fullName, s.account.address) action:NULL keyEquivalent:@""];
        [[fromPopUp cell] setAltersStateOfSelectedItem:NO];
        NSUInteger i = [_servers indexOfObjectIdenticalTo:server];
        [fromPopUp selectItemAtIndex:i == NSNotFound ? 0 : i];
        [fromPopUp synchronizeTitleAndSelectedItem];
        [toField setStringValue:draft.to ?: @""], [ccField setStringValue:draft.cc ?: @""], [bccField setStringValue:draft.bcc ?: @""], [subjectField setStringValue:draft.subject ?: @""];
        NSString *text = draft.text ?: @"";
        // The answers begin with the lines where the person writes; the words of a link go before the signature.
        _quote = signs && [text hasPrefix:@"\n"] ? text : @"";
        _signature = self.server.account.signature;
        if (signs) text = [NSString stringWithFormat:@"%@%@%@", [_quote length] ? @"" : text, Signed(_signature), _quote];
        else if (!Find(text, _signature).length) _signature = nil;
        [textView setString:text];
        [textView setFont:[NSFont userFontOfSize:12]];
        [textView setAllowsUndo:YES];
        [textView setSelectedRange:NSMakeRange(0, 0)];
        _completer = [[MLCompleter alloc] initWithFields:@[ toField, ccField, bccField ] book:[MLAddressBook shared]];
        [self _showParts];
        [self _showTitle];
        _kept = [self _state];
    }
    return self;
}

// MARK: - The signature

// That of the other account goes where that of the one of before was. If the person took it away or changed it, nothing is touched.
- (void)chooseSender:(id)sender {
    NSString *new = self.server.account.signature, *text = [textView string], *put;
    if ([new isEqualToString:_signature ?: @""]) return;
    NSRange r = Find(text, _signature);
    if (r.length) {
        put = [new length] ? [@"-- \n" stringByAppendingString:new] : @"";
        // Without one, the empty line before it goes too.
        if (![new length]) for (int i = 0; i < 2 && r.location && [text characterAtIndex:r.location - 1] == '\n'; i++) r.location--, r.length++;
    } else {
        if ([_signature length] || !_signature) return;
        r = NSMakeRange([text length] - ([_quote length] && [text hasSuffix:_quote] ? [_quote length] : 0), 0);
        put = Signed(new);
    }
    NSRange at = [textView selectedRange];
    if (![textView shouldChangeTextInRange:r replacementString:put]) return;
    [textView replaceCharactersInRange:r withString:put];
    [textView didChangeText];
    _signature = new;
    // The person goes on where it was.
    if (NSMaxRange(at) <= r.location) [textView setSelectedRange:at];
}

- (void)show {
    if (![window isVisible]) {
        [window center];
        // Each one a little lower, so that all are seen.
        static NSPoint next;
        next = [window cascadeTopLeftFromPoint:next];
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:[[toField stringValue] length] ? (id)textView : toField];
    } else [window makeKeyAndOrderFront:nil];
}

- (MLServer *)server { return _servers[MAX(0, [fromPopUp indexOfSelectedItem])]; }

- (void)_showTitle {
    NSString *subject = [subjectField stringValue];
    [window setTitle:[subject length] ? subject : @"New Message"];
}
- (void)controlTextDidChange:(NSNotification *)notification { if ([notification object] == subjectField) [self _showTitle]; }

// What is being written in a field counts, and the person goes on where it was.
- (void)_finishField {
    id editor = [window firstResponder];
    if (editor == textView || ![editor isKindOfClass:[NSTextView class]]) return;
    id field = [editor delegate];
    [window makeFirstResponder:nil];
    if ([field isKindOfClass:[NSTextField class]]) [window makeFirstResponder:field];
}

- (NSArray *)_state {
    return @[ [[toField stringValue] copy], [[ccField stringValue] copy], [[bccField stringValue] copy], [[subjectField stringValue] copy], [[textView string] copy], [_parts copy] ];
}

- (MLDraft *)_draft {
    MLDraft *d = [MLDraft new];
    MLAccount *a = self.server.account;
    d.name = a.fullName, d.address = a.address;
    d.to = [toField stringValue], d.cc = [ccField stringValue], d.bcc = [bccField stringValue], d.subject = [subjectField stringValue];
    d.text = [textView string], d.parts = _parts, d.answers = _answers, d.before = _before;
    return d;
}

// MARK: - What goes with it

static NSString *Size(NSUInteger n) {
    return n < 1024 ? [NSString stringWithFormat:@"%lu bytes", (unsigned long)n] : n < 1048576 ? [NSString stringWithFormat:@"%.0f KB", n / 1024.] : [NSString stringWithFormat:@"%.1f MB", n / 1048576.];
}

- (void)_showParts {
    [partPopUp removeAllItems];
    NSUInteger all = 0;
    for (MLPart *p in _parts) {
        [[partPopUp menu] addItemWithTitle:[NSString stringWithFormat:@"%@ (%@)", p.name, Size([p.data length])] action:NULL keyEquivalent:@""];
        all += [p.data length];
    }
    [[partPopUp cell] setAltersStateOfSelectedItem:NO];
    BOOL some = [_parts count] > 0;
    if (some) [partPopUp selectItemAtIndex:[_parts count] - 1], [partPopUp synchronizeTitleAndSelectedItem];
    [partPopUp setHidden:!some], [removeButton setHidden:!some];
    [statusText setStringValue:!some ? @"" : [NSString stringWithFormat:[_parts count] == 1 ? @"%lu file, %@" : @"%lu files, %@", (unsigned long)[_parts count], Size(all)]];
}

- (void)attach:(id)sender {
    if (_sending) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    [panel setTitle:@"Attach"];
    [panel setAllowsMultipleSelection:YES];
    [panel setCanChooseDirectories:NO];
    if ([panel runModalForTypes:nil] != NSOKButton) return;
    for (NSString *file in [panel filenames]) {
        BOOL directory = NO;
        NSData *data = [[NSFileManager defaultManager] fileExistsAtPath:file isDirectory:&directory] && !directory ? [NSData dataWithContentsOfFile:file] : nil;
        if (!data) {
            NSRunAlertPanel(@"Attach", directory ? @"%@ is a folder. Only files can be attached." : @"%@ could not be read.", @"OK", nil, nil, [file lastPathComponent]);
            continue;
        }
        MLPart *part = [MLPart new];
        part.name = [file lastPathComponent], part.type = MLTypeOfFile(file), part.data = data;
        [_parts addObject:part];
    }
    [self _showParts];
}

- (void)removePart:(id)sender {
    NSInteger i = [partPopUp indexOfSelectedItem];
    if (_sending || i < 0 || i >= (NSInteger)[_parts count]) return;
    [_parts removeObjectAtIndex:i];
    [self _showParts];
}

// MARK: - To keep it

- (NSString *)_newFile {
    // The name says when and what, and it cannot leave the directory.
    char when[40];
    time_t t = time(NULL);
    struct tm a;
    localtime_r(&t, &a);
    strftime(when, sizeof when, "%Y-%m-%d %H.%M", &a);
    NSMutableCharacterSet *bad = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [bad addCharactersInString:@" -_,"];
    [bad invert];
    NSString *subject = [[[subjectField stringValue] componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@""];
    if ([subject length] > 40) subject = [subject substringWithRange:[subject rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 40)]];
    NSString *name = [[NSString stringWithFormat:@"%@ %s", subject, when] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]], *file;
    for (int i = 1; i < 1000; i++) {
        file = [[_owner draftDirectory] stringByAppendingPathComponent:[NSString stringWithFormat:i == 1 ? @"%@.eml" : @"%@ %d.eml", name, i]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:file]) break;
    }
    return file;
}

- (BOOL)_keep {
    [self _finishField];
    NSString *file = _file ?: [self _newFile];
    NSError *error = nil;
    if (![[[self _draft] dataToKeep:YES] writeToFile:file options:NSAtomicWrite error:&error]) {
        NSRunAlertPanel(@"Save Draft", @"The draft could not be saved. %@", @"OK", nil, nil, [error localizedDescription] ?: @"");
        return NO;
    }
    _file = file, _kept = [self _state];
    [statusText setStringValue:@"Saved as a draft."];
    return YES;
}
- (void)saveDraft:(id)sender { if (!_sending) [self _keep]; }

- (BOOL)mayClose {
    if (_done) return YES;
    [self _finishField];
    if (_sending) { [window makeKeyAndOrderFront:nil]; NSRunAlertPanel(@"Mail", @"The message is being sent. Wait a moment.", @"OK", nil, nil); return NO; }
    if ([[self _state] isEqual:_kept]) return YES;
    [window makeKeyAndOrderFront:nil];
    NSInteger answer = NSRunAlertPanel(@"Close Message", @"“%@” has not been sent. Save it as a draft to go on another day?", @"Save Draft", @"Don't Save", @"Cancel", [window title]);
    if (answer == NSAlertDefaultReturn) return [self _keep];
    return answer == NSAlertAlternateReturn;
}

- (BOOL)windowShouldClose:(id)sender { return [self mayClose]; }
- (void)windowWillClose:(NSNotification *)notification { _done = YES; [_completer stop]; [window setDelegate:nil]; [_owner composeEnded:self]; }

// MARK: - To send it

- (void)_setSending:(BOOL)sending {
    _sending = sending;
    for (NSControl *c in @[ toField, ccField, bccField, subjectField, fromPopUp, partPopUp, sendButton, attachButton, removeButton ]) [c setEnabled:!sending];
    [textView setEditable:!sending];
    // A question may come at once.
    [window displayIfNeeded];
}

- (void)send:(id)sender {
    if (_sending || _done) return;
    [self _finishField];
    MLDraft *draft = [self _draft];
    NSString *wrong = nil;
    NSArray *receivers = [draft receivers:&wrong];
    _people = [draft people];
    if (wrong) { NSRunAlertPanel(@"Send", @"“%@” is not a mail address. They are written like name@place.com, with commas between them.", @"OK", nil, nil, wrong); return; }
    if (![receivers count]) { NSRunAlertPanel(@"Send", @"Write who the message is for.", @"OK", nil, nil); [window makeFirstResponder:toField]; return; }
    if (![[draft.subject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length]
        && NSRunAlertPanel(@"Send", @"The message has no subject.", @"Send", @"Cancel", nil) != NSAlertDefaultReturn) return;
    MLServer *server = self.server;
    if (![server.password length] && ![_owner windowAsksPassword:server saying:@""]) return;
    [self _give:[draft dataToKeep:NO] to:receivers by:server];
}

- (void)_give:(NSData *)raw to:(NSArray *)receivers by:(MLServer *)server {
    [self _setSending:YES];
    [statusText setStringValue:[NSString stringWithFormat:[receivers count] == 1 ? @"Sending to %lu person..." : @"Sending to %lu people...", (unsigned long)[receivers count]]];
    MLSend(raw, server.account.address, receivers, server.account, server.password, ^(NSError *error) { [self _answered:error raw:raw to:receivers by:server]; });
}

- (void)_answered:(NSError *)error raw:(NSData *)raw to:(NSArray *)receivers by:(MLServer *)server {
    [self _setSending:NO];
    if (!error) {
        _done = YES;
        if (_file) [[NSFileManager defaultManager] removeItemAtPath:_file error:NULL];
        [_owner compose:self sent:raw by:server];
        [window close];
        return;
    }
    NSString *why = [error localizedDescription];
    [statusText setStringValue:[error code] == MLErrorUncertain ? @"It is not known if it was sent." : @"It was not sent."];
    if ([error code] == MLErrorPassword) {
        if ([_owner windowAsksPassword:server saying:why]) [self _give:raw to:receivers by:server];
    } else if ([error code] == MLErrorCertificate) {
        NSString *print = [error userInfo][MLErrorPrint];
        if ([print length] && NSRunAlertPanel(@"Server Not Known", @"%@\n\nSomebody could be in the middle and read your mail. If the server is yours, "
            @"compare its print:\n%@", @"Cancel", @"Trust It", nil, why, print) == NSAlertAlternateReturn) {
            [_owner composeTrusts:server print:print];
            [self _give:raw to:receivers by:server];
        }
    } else NSRunAlertPanel(@"Send", @"%@", @"OK", nil, nil, why);
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a = [item action];
    if (sel_isEqual(a, @selector(removePart:))) return !_sending && [_parts count];
    if (sel_isEqual(a, @selector(send:)) || sel_isEqual(a, @selector(attach:)) || sel_isEqual(a, @selector(saveDraft:))) return !_sending;
    return YES;
}
@end
