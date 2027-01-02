// SPDX-License-Identifier: BSD-2-Clause
#import "MLController.h"
#import "MLWindow.h"
#import "MLAccountPanel.h"
#import "MLCompose.h"
#import "MLSignaturePanel.h"
#import "MLRulesPanel.h"
#import "MLPictures.h"
#import "MLMasterPanel.h"
#import "MLAddressBook.h"
#include <sys/resource.h>

@implementation MLApplication
// AppKit makes the panel the key window before showing it, when a window cannot be it yet.
- (NSInteger)runModalForWindow:(NSWindow *)window {
    [self performSelector:@selector(_makeKey:) withObject:window afterDelay:0 inModes:@[ NSModalPanelRunLoopMode ]];
    NSInteger answer = [super runModalForWindow:window];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_makeKey:) object:window];
    return answer;
}
- (void)_makeKey:(NSWindow *)window { if ([self isActive] && [self modalWindow] == window) [window makeKeyWindow]; }
@end

@interface MLController () <MLWindowOwner, MLComposeOwner>
@end

@implementation MLController {
    MLWindow *_window;
    NSMutableArray *_servers, *_writing;
    NSTimer *_clock;
    // The copies of what was sent that are on their way.
    int _leaving;
    // Without the number, and the number that it shows.
    NSImage *_icon;
    NSUInteger _unread;
    NSMutableDictionary *_sounds;
    MLPasswords *_passwords;
}

static NSString *Place(void) {
    return [[NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject] stringByAppendingPathComponent:@"Mail"];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    // If it breaks, what it knew is not left in a file.
    struct rlimit none = { 0, 0 };
    setrlimit(RLIMIT_CORE, &none);
    _servers = [NSMutableArray array], _writing = [NSMutableArray array];
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{ @"PlaySounds" : @YES }];
    [[NSFileManager defaultManager] createDirectoryAtPath:Place() withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
    _window = [MLWindow new];
    _window.owner = self;
    _passwords = [[MLPasswords alloc] initWithFile:[Place() stringByAppendingPathComponent:@"Passwords"]];
    for (NSDictionary *saved in [[NSUserDefaults standardUserDefaults] arrayForKey:@"Accounts"]) {
        MLServer *server = [self _serverFor:[[MLAccount alloc] initWithDictionary:saved]];
        server.password = [_passwords passwordFor:[self _keyOf:server.account]];
        if (server) [_servers addObject:server];
    }
    [_window show];
    [self performSelector:@selector(_begin) withObject:nil afterDelay:0];
    _clock = [NSTimer scheduledTimerWithTimeInterval:300 target:self selector:@selector(_look:) userInfo:nil repeats:YES];
}

- (void)_begin {
    BOOL open = ![_servers count] || [self windowUnlocks];
    [_window setServers:_servers];
    if (![_servers count]) [self addAccount:nil];
    else if (open) [_window checkMail:nil];
}

- (void)applicationWillTerminate:(NSNotification *)notification { for (MLServer *s in _servers) [s stop]; }
- (void)showInfoPanel:(id)sender {
    if (!infoPanel) {
        if (![NSBundle loadNibNamed:@"InfoPanel" owner:self]) return;
        NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
        [versionText setStringValue:[NSString stringWithFormat:@"Release %@", info[@"ApplicationRelease"]]];
        [copyrightText setStringValue:info[@"Copyright"] ?: @""];
        [infoPanel center];
    }
    [infoPanel makeKeyAndOrderFront:nil];
}
- (void)showMail:(id)sender { [_window show]; }
- (void)_look:(NSTimer *)timer { for (MLServer *s in _servers) if ([s.password length]) [s readMailbox:@"INBOX"]; }

- (MLServer *)_serverFor:(MLAccount *)account {
    // Only letters that cannot leave the directory.
    NSMutableString *name = [[self _keyOf:account] mutableCopy];
    [name replaceOccurrencesOfString:@"/" withString:@"_" options:0 range:NSMakeRange(0, [name length])];
    MLStore *store = [[MLStore alloc] initWithDirectory:[Place() stringByAppendingPathComponent:name]];
    if (!store) { NSRunAlertPanel(@"Mail", @"The mail of %@ that is in this computer could not be opened.", @"OK", nil, nil, account.name); return nil; }
    return [[MLServer alloc] initWithAccount:account store:store];
}

- (NSString *)_keyOf:(MLAccount *)account { return [NSString stringWithFormat:@"%@@%@", account.user, account.host]; }

- (void)_save {
    NSMutableArray *all = [NSMutableArray array];
    for (MLServer *s in _servers) [all addObject:s.account.dictionary];
    [[NSUserDefaults standardUserDefaults] setObject:all forKey:@"Accounts"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// MARK: - The passwords

// Only if the person said so.
- (void)_keep:(NSString *)password for:(MLAccount *)account {
    if (![_passwords keep:password for:[self _keyOf:account]] && password)
        NSRunAlertPanel(@"Mail", @"The password could not be kept. It will be asked for again next time.", @"OK", nil, nil);
}

- (BOOL)windowUnlocks {
    if (!_passwords.isLocked) return YES;
    if (![MLMasterPanel unlock:_passwords]) return NO;
    // One that was removed meanwhile could not be taken out.
    NSMutableArray *keys = [NSMutableArray array];
    for (MLServer *s in _servers) [keys addObject:[self _keyOf:s.account]];
    [_passwords keepOnly:keys];
    for (MLServer *s in _servers) if (![s.password length]) s.password = [_passwords passwordFor:[self _keyOf:s.account]];
    return YES;
}

- (void)editMaster:(id)sender { if ([self windowUnlocks]) [MLMasterPanel change:_passwords]; }

- (BOOL)windowAsksPassword:(MLServer *)server saying:(NSString *)why {
    // By itself it asks only once; then, when the person wants to do something.
    if (_passwords.isLocked && ([why length] || ![self windowUnlocks])) return NO;
    if (![why length] && [server.password length]) return YES;
    NSString *password = nil;
    BOOL keep = NO;
    if ([server.password length]) NSRunAlertPanel(server.account.name, @"%@", @"OK", nil, nil, why);
    if (![MLAccountPanel accountFrom:server.account password:&password keep:&keep]) return NO;
    server.password = password;
    [self _keep:keep ? password : nil for:server.account];
    return YES;
}

// MARK: - What is told without looking at the window

// On the icon, those of the inboxes that are not read.
- (void)windowCounts {
    NSUInteger all = 0;
    for (MLServer *s in _servers) for (MLMailbox *box in [s.store mailboxes]) if ([box.use isEqualToString:@"inbox"]) all += box.unread;
    if (all == _unread) return;
    _unread = all;
    if (!_icon) _icon = [NSImage imageNamed:@"Mail"];
    if (!_icon) return;
    NSSize size = [_icon size];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(64, 64)];
    [image lockFocus];
    [_icon drawAtPoint:NSMakePoint(floor((64 - size.width) / 2), floor((64 - size.height) / 2)) fromRect:NSMakeRect(0, 0, size.width, size.height) operation:NSCompositeSourceOver fraction:1];
    if (all) {
        NSString *text = all > 999 ? @"999+" : [NSString stringWithFormat:@"%lu", (unsigned long)all];
        NSDictionary *how = @{ NSFontAttributeName : [NSFont boldSystemFontOfSize:11], NSForegroundColorAttributeName : [NSColor whiteColor] };
        NSSize words = [text sizeWithAttributes:how];
        CGFloat wide = MAX(17, ceil(words.width) + 9);
        NSRect r = NSMakeRect(61 - wide, 44, wide, 17);
        [[NSColor colorWithCalibratedWhite:0 alpha:.35] set];
        [[NSBezierPath bezierPathWithRoundedRect:NSOffsetRect(r, 1, -1) xRadius:8.5 yRadius:8.5] fill];
        [[NSColor whiteColor] set];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:8.5 yRadius:8.5] fill];
        [[NSColor colorWithCalibratedRed:.72 green:.08 blue:.08 alpha:1] set];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 1.5, 1.5) xRadius:7 yRadius:7] fill];
        [text drawAtPoint:NSMakePoint(round(NSMidX(r) - words.width / 2), round(NSMidY(r) - words.height / 2)) withAttributes:how];
    }
    // In points: what is drawn in an image is lost when AppKit copies it.
    NSBitmapImageRep *points = [[NSBitmapImageRep alloc] initWithFocusedViewRect:NSMakeRect(0, 0, 64, 64)];
    [image unlockFocus];
    if (!points) return;
    image = [[NSImage alloc] initWithSize:NSMakeSize(64, 64)];
    [image addRepresentation:points];
    [NSApp setApplicationIconImage:image];
}

- (void)windowReceives { [self _play:@"Received"]; }

- (void)_play:(NSString *)name {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"PlaySounds"]) return;
    if (!_sounds) _sounds = [NSMutableDictionary dictionary];
    NSSound *sound = _sounds[name];
    NSString *path = sound ? nil : [[NSBundle mainBundle] pathForResource:name ofType:@"wav"];
    if (path) sound = [[NSSound alloc] initWithContentsOfFile:path byReference:NO];
    if (!sound) return;
    _sounds[name] = sound;
    // While it sounds already it is not heard twice: two accounts can receive at once.
    [sound play];
}

- (void)toggleSounds:(id)sender {
    NSUserDefaults *saved = [NSUserDefaults standardUserDefaults];
    BOOL on = ![saved boolForKey:@"PlaySounds"];
    [saved setBool:on forKey:@"PlaySounds"];
    [saved synchronize];
    if (on) [self _play:@"Received"];
}

- (void)windowTrusts:(MLServer *)server print:(NSString *)print { server.account.trusted = print; [self _save]; }

- (void)composeTrusts:(MLServer *)server print:(NSString *)print { server.account.outTrusted = print; [self _save]; }

// MARK: - To write

- (NSArray *)addresses { return [_servers valueForKeyPath:@"account.address"]; }
- (NSArray *)servers { return _servers; }
- (NSString *)draftDirectory {
    NSString *place = [Place() stringByAppendingPathComponent:@"Drafts"];
    [[NSFileManager defaultManager] createDirectoryAtPath:place withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
    return place;
}

- (void)windowWrites:(MLDraft *)draft from:(MLServer *)server { [self _write:draft from:server file:nil signs:YES]; }

- (void)_write:(MLDraft *)draft from:(MLServer *)server file:(NSString *)file signs:(BOOL)signs {
    if (![_servers count]) { NSRunAlertPanel(@"Mail", @"An account is needed to write. It is added in the Accounts menu.", @"OK", nil, nil); return; }
    MLCompose *one = [[MLCompose alloc] initWithDraft:draft server:server ?: _window.server ?: _servers[0] file:file signs:signs owner:self];
    if (!one) return;
    [_writing addObject:one];
    // After the panel that asked for it: when it goes, the window of before comes in front.
    [one performSelector:@selector(show) withObject:nil afterDelay:0];
}

- (void)newMessage:(id)sender { [self windowWrites:[MLDraft new] from:nil]; }

- (void)openDraft:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    [panel setTitle:@"Open Draft"];
    [panel setAllowsMultipleSelection:NO];
    if ([panel runModalForDirectory:[self draftDirectory] file:nil types:@[ @"eml" ]] != NSOKButton) return;
    NSString *file = [panel filename];
    // One that is open already is not opened twice.
    for (MLCompose *one in _writing) if ([one.file isEqualToString:file]) { [one performSelector:@selector(show) withObject:nil afterDelay:0]; return; }
    NSData *raw = [NSData dataWithContentsOfFile:file];
    if (!raw) { NSRunAlertPanel(@"Open Draft", @"%@ could not be read.", @"OK", nil, nil, [file lastPathComponent]); return; }
    MLDraft *draft = [[MLDraft alloc] initWithData:raw];
    MLServer *from = nil;
    for (MLServer *s in _servers) if ([s.account.address caseInsensitiveCompare:draft.address ?: @""] == NSOrderedSame) from = s;
    // A message that came is not a draft: it is not written over.
    [self _write:draft from:from file:[[file stringByDeletingLastPathComponent] isEqualToString:[self draftDirectory]] ? file : nil signs:NO];
}

- (void)composeEnded:(MLCompose *)compose { [_writing performSelector:@selector(removeObject:) withObject:compose afterDelay:0]; }

- (void)compose:(MLCompose *)compose sent:(NSData *)raw by:(MLServer *)server {
    [self _play:@"Sent"];
    if ([MLAddressBook learns]) [[MLAddressBook shared] wroteTo:compose.people];
    for (MLServer *s in _servers) {
        NSDictionary *places = [s.store placesOf:compose.answers];
        for (NSString *path in places) [s mark:MLMarkAnswered as:YES messages:places[path] of:path];
    }
    // Gmail leaves the copy by itself.
    if ([server.account.outHost isEqualToString:@"smtp.gmail.com"]) { [server readMailboxes]; [_window sentBy:server]; return; }
    // Here meanwhile: the person may leave, or the server not answer.
    NSString *place = [Place() stringByAppendingPathComponent:@"Sent"], *file = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:place withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
    for (int i = 0; !file || [[NSFileManager defaultManager] fileExistsAtPath:file]; i++) file = [place stringByAppendingPathComponent:[NSString stringWithFormat:@"%.0f-%d.eml", [[NSDate date] timeIntervalSince1970], i]];
    BOOL kept = [raw writeToFile:file atomically:YES];
    _leaving++;
    [server leaveCopy:raw then:^(BOOL left) {
        self->_leaving--;
        if (left) { if (kept) [[NSFileManager defaultManager] removeItemAtPath:file error:NULL]; return; }
        NSRunAlertPanel(@"Mail", @"The message was sent, but its copy could not be left in the mailbox of what was sent. %@", @"OK", nil, nil,
            kept ? [@"It is in " stringByAppendingString:file] : @"");
    }];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    for (MLCompose *one in [_writing copy]) if (![one mayClose]) return NSTerminateCancel;
    // What was ordered and the servers do not know yet.
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:10];
    while ((_leaving || [[_servers valueForKeyPath:@"@sum.changes"] intValue]) && [end timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
    return NSTerminateNow;
}

// MARK: - The accounts

- (void)addAccount:(id)sender {
    if (![self windowUnlocks]) return;
    NSString *password = nil;
    BOOL keep = NO;
    MLAccount *account = [MLAccountPanel accountFrom:nil password:&password keep:&keep];
    if (!account) return;
    for (MLServer *s in _servers) if ([[self _keyOf:s.account] isEqualToString:[self _keyOf:account]]) {
        NSRunAlertPanel(@"Add Account", @"%@ is already here.", @"OK", nil, nil, account.address);
        return;
    }
    MLServer *server = [self _serverFor:account];
    if (!server) return;
    server.password = password;
    if (keep) [self _keep:password for:account];
    [_servers addObject:server];
    [self _save];
    [_window setServers:_servers];
    [server readMailboxes];
    [server readMailbox:@"INBOX"];
}

- (void)removeAccount:(id)sender {
    if (![_servers count]) return;
    // That of the mailbox that is chosen.
    MLServer *server = _window.server ?: [_servers firstObject];
    for (MLCompose *one in _writing) if (one.server == server) {
        NSRunAlertPanel(@"Remove Account", @"There is a message of %@ that is being written. Send it or close it first.", @"OK", nil, nil, server.account.name);
        return;
    }
    if (NSRunAlertPanel(@"Remove Account", @"The copy of the mail of %@ in this computer will be deleted. In the server nothing changes.", @"Cancel", @"Remove", nil,
        server.account.name) != NSAlertAlternateReturn) return;
    [server stop];
    [_servers removeObject:server];
    [self _keep:nil for:server.account];
    [[MLAddressBook shared] setKnows:NO account:[self _keyOf:server.account]];
    [self _save];
    [_window setServers:_servers];
    [[NSFileManager defaultManager] removeItemAtPath:server.store.directory error:NULL];
}

- (void)editAccount:(id)sender {
    if (![_servers count] || ![self windowUnlocks]) return;
    MLServer *server = _window.server ?: _servers[0];
    NSString *password = nil;
    BOOL keep = [_passwords passwordFor:[self _keyOf:server.account]] != nil;
    if (![MLAccountPanel changeAccount:server.account password:&password keep:&keep]) return;
    // One that is not written stays as it was.
    if ([password length]) server.password = password;
    [self _keep:keep && [server.password length] ? server.password : nil for:server.account];
    [self _save];
}

- (void)editSignatures:(id)sender {
    if (![_servers count]) return;
    MLServer *server = _window.server ?: _servers[0];
    if ([MLSignaturePanel changeSignaturesOf:[_servers valueForKey:@"account"] first:server.account]) [self _save];
}

- (void)editRules:(id)sender {
    if ([_servers count] && [MLRulesPanel changeRulesOf:_servers first:_window.server from:_window.address]) [self _save], [_window rulesChanged];
}

- (void)editAddresses:(id)sender { [MLAddressPanel change:[MLAddressBook shared]]; }

// The first time, those of the last messages that were sent: who begins with Mail has written to people before.
- (void)windowKnowsMailboxesOf:(MLServer *)server {
    NSString *key = [self _keyOf:server.account];
    MLAddressBook *book = [MLAddressBook shared];
    if (![MLAddressBook learns] || [book knows:key]) return;
    for (MLMailbox *box in [server.store mailboxes]) if ([box.use isEqualToString:@"sent"] && box.canOpen) {
        [server readReceiversOf:box.path then:^(NSArray *people) {
            if (!people || [book knows:key]) return;
            [book setKnows:YES account:key];
            [book wroteTo:people];
        }];
        return;
    }
}

- (void)editPictures:(id)sender { if ([MLPicturesPanel changeDomains]) [_window picturesChanged]; }

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a = [item action];
    if (sel_isEqual(a, @selector(toggleSounds:))) {
        NSString *title = [[NSUserDefaults standardUserDefaults] boolForKey:@"PlaySounds"] ? @"Turn Sounds Off" : @"Turn Sounds On";
        if (![[item title] isEqualToString:title]) [item setTitle:title];
    }
    return [_servers count] || (!sel_isEqual(a, @selector(removeAccount:)) && !sel_isEqual(a, @selector(editAccount:)) && !sel_isEqual(a, @selector(editSignatures:)) && !sel_isEqual(a, @selector(editRules:)) && !sel_isEqual(a, @selector(newMessage:)) && !sel_isEqual(a, @selector(openDraft:)));
}
@end
