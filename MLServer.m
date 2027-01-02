// SPDX-License-Identifier: BSD-2-Clause
#import "MLServer.h"
#import "MLText.h"
#import "MLConversation.h"
#import "MLSecure.h"
#include <time.h>
#include <unistd.h>
#include <errno.h>
#include <poll.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/socket.h>

NSString *const MLErrorDomain = @"MLErrorDomain";
NSString *const MLErrorPrint = @"MLErrorPrint";

// That of this computer, unless it is only a mark for the name of the user.
NSString *MLOwnName(void) { NSString *name = NSFullUserName() ?: @""; return [name rangeOfString:@"&"].length ? @"" : name; }

NSString *MLCleanSignature(NSString *written) {
    written = [[written ?: @"" stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    NSMutableArray *lines = [[written componentsSeparatedByString:@"\n"] mutableCopy];
    BOOL (^empty)(NSString *) = ^BOOL(NSString *line) { return ![[line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length]; };
    while ([lines count] && (empty(lines[0]) || [[lines[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] isEqualToString:@"--"])) [lines removeObjectAtIndex:0];
    while ([lines count] && empty([lines lastObject])) [lines removeLastObject];
    return [lines componentsJoinedByString:@"\n"];
}

@implementation MLAccount
- (instancetype)initWithDictionary:(NSDictionary *)saved {
    if ((self = [super init])) {
        _name = [saved[@"Name"] copy], _address = [saved[@"Address"] copy], _user = [saved[@"User"] copy];
        _host = [saved[@"Host"] copy], _trusted = [saved[@"Trusted"] copy];
        _port = [saved[@"Port"] intValue] ?: 993;
        _fullName = [saved[@"FullName"] copy] ?: MLOwnName();
        _outTrusted = [saved[@"OutTrusted"] copy];
        _signature = MLCleanSignature(saved[@"Signature"]);
        NSMutableArray *rules = [NSMutableArray array];
        for (id one in [saved[@"Rules"] isKindOfClass:[NSArray class]] ? saved[@"Rules"] : @[]) [rules addObject:[[MLRule alloc] initWithDictionary:one]];
        _rules = [rules copy];
        // An account of before did not know how to send.
        BOOL apple = [_host isEqualToString:@"imap.mail.me.com"];
        _outHost = [saved[@"OutHost"] copy] ?: [_host hasPrefix:@"imap."] ? [@"smtp." stringByAppendingString:[_host substringFromIndex:5]] : _host;
        _outPort = [saved[@"OutPort"] intValue] ?: apple ? 587 : 465;
    }
    return self;
}
- (NSDictionary *)dictionary {
    return @{ @"Name" : _name ?: @"", @"Address" : _address ?: @"", @"User" : _user ?: @"", @"Host" : _host ?: @"", @"Port" : @(_port),
        @"Trusted" : _trusted ?: @"", @"FullName" : _fullName ?: @"", @"OutHost" : _outHost ?: @"", @"OutPort" : @(_outPort),
        @"OutTrusted" : _outTrusted ?: @"", @"Signature" : _signature ?: @"", @"Rules" : [_rules ?: @[] valueForKey:@"dictionary"] };
}
@end

@interface MLMove ()
@property (copy) NSString *from, *to;
// Those of -[MLStore keysOf:in:].
@property (copy) NSArray *keys;
// Only of the thread of the server. The number that each one had and the one that it has there.
@property (strong) NSMutableDictionary *there;
@property unsigned validity;
// The server did not say where it left some.
@property BOOL lost;
@end
@implementation MLMove
- (instancetype)init { if ((self = [super init])) _there = [NSMutableDictionary dictionary]; return self; }
@end

@implementation MLServer {
    NSCondition *_bell;
    // Of blocks. Those of the person go first.
    NSMutableArray *_urgent, *_waiting;
    NSMutableSet *_pending;
    BOOL _ended;
    // Only of the thread.
    mailimap *_imap;
    NSString *_open;
    MLMailbox *_box;
    NSError *_why;
    // After a refusal it does not insist by itself: some servers lock the account.
    NSString *_refused;
    NSUInteger _changes;
    // What takes it out of listening, and if it is.
    int _wake[2];
    BOOL _listening;
    // How many times something was looked for.
    NSUInteger _searches;
    // Only of the thread: how the inbox was when it was read, if the server cannot tell, and when it last went away.
    unsigned _exists, _next;
    BOOL _deaf;
    time_t _gone;
    // path -> the number of one that went and came back -> the new one that it has.
    NSMutableDictionary *_renamed;
}

- (instancetype)initWithAccount:(MLAccount *)account store:(MLStore *)store {
    if ((self = [super init])) {
        _account = account, _store = store;
        _bell = [NSCondition new];
        _urgent = [NSMutableArray array], _waiting = [NSMutableArray array], _pending = [NSMutableSet set];
        _renamed = [NSMutableDictionary dictionary];
        if (pipe(_wake)) _wake[0] = _wake[1] = -1;
        for (int i = 0; i < 2; i++) fcntl(_wake[i], F_SETFL, O_NONBLOCK), fcntl(_wake[i], F_SETFD, FD_CLOEXEC);
        // A connection that is cut is an error, not the end of the program.
        signal(SIGPIPE, SIG_IGN);
        [NSThread detachNewThreadSelector:@selector(_work) toTarget:self withObject:nil];
    }
    return self;
}

- (void)dealloc { for (int i = 0; i < 2; i++) if (_wake[i] >= 0) close(_wake[i]); }

- (void)leaveCopy:(NSData *)raw then:(void (^)(BOOL left))then {
    [self _later:^{
        NSString *path = nil;
        for (MLMailbox *box in [self->_store mailboxes]) if ([box.use isEqualToString:@"sent"]) path = box.path;
        BOOL left = path && [self _leave:raw in:path];
        [self _say:^(id<MLServerDelegate> d) { then(left); }];
        if (left) [self readMailbox:path];
    } urgent:YES];
}

- (BOOL)_leave:(NSData *)raw in:(NSString *)path {
    [self _doing:@"Leaving the copy of what was sent"];
    return [self _try:^{
        struct mailimap_flag_list *flags = mailimap_flag_list_new_empty();
        mailimap_flag_list_add(flags, mailimap_flag_new_seen());
        int code = mailimap_append(self->_imap, [path UTF8String], flags, NULL, [raw bytes], [raw length]);
        mailimap_flag_list_free(flags);
        return code;
    } saying:@"The copy of what was sent could not be left."];
}

- (void)stop {
    [_bell lock];
    _ended = YES;
    [_urgent removeAllObjects], [_waiting removeAllObjects];
    [self _ring];
    [_bell unlock];
}

- (void)_later:(void (^)(void))work urgent:(BOOL)urgent {
    [_bell lock];
    if (!_ended) [urgent ? _urgent : _waiting addObject:[work copy]];
    [self _ring];
    [_bell unlock];
}
// With the bell locked.
- (void)_ring {
    [_bell signal];
    if (_listening) (void)!write(_wake[1], "", 1);
}

- (void)_work {
    for (;;) @autoreleasepool {
        [_bell lock];
        // After a little rest it listens: the person may be going from one message to another.
        BOOL listens = _imap && !_deaf && _wake[0] >= 0;
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:3];
        while (!_ended && ![_urgent count] && ![_waiting count]) {
            if (!listens) [_bell wait];
            else if (![_bell waitUntilDate:until]) break;
        }
        if (_ended) { [_bell unlock]; break; }
        if (![_urgent count] && ![_waiting count]) {
            _listening = YES;
            [_bell unlock];
            [self _listen];
            [_bell lock];
            _listening = NO;
            char some[16];
            while (read(_wake[0], some, sizeof some) > 0);
            [_bell unlock];
            continue;
        }
        NSMutableArray *from = [_urgent count] ? _urgent : _waiting;
        void (^work)(void) = from[0];
        [from removeObjectAtIndex:0];
        [_bell unlock];
        work();
        work = nil;
        [_bell lock];
        BOOL rest = ![_urgent count] && ![_waiting count];
        [_bell unlock];
        if (rest) [self _say:^(id<MLServerDelegate> d) { [d server:self isDoing:nil]; }];
    }
    [self _close:YES];
}

- (void)_say:(void (^)(id<MLServerDelegate>))what {
    [self performSelectorOnMainThread:@selector(_told:) withObject:[what copy] waitUntilDone:NO];
}
- (void)_told:(void (^)(id<MLServerDelegate>))what { if (_delegate && !_ended) what(_delegate); }
- (void)_doing:(NSString *)what { [self _say:^(id<MLServerDelegate> d) { [d server:self isDoing:what]; }]; }

// MARK: - The connection

- (void)_close:(BOOL)politely {
    if (!_imap) return;
    if (politely && _imap->imap_stream) mailimap_logout(_imap);
    // libetpan says goodbye by itself, and would wait for the answer of one that is dead.
    else if (_imap->imap_stream) shutdown(mailstream_low_get_fd(mailstream_get_low(_imap->imap_stream)), SHUT_RDWR);
    mailimap_free(_imap);
    _imap = NULL, _open = nil, _box = nil;
}

- (BOOL)_fail:(int)code because:(NSString *)why more:(NSDictionary *)more {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:why forKey:NSLocalizedDescriptionKey];
    if (more) [info addEntriesFromDictionary:more];
    NSError *error = _why = [NSError errorWithDomain:MLErrorDomain code:code userInfo:info];
    [self _close:NO];
    // Without a connection what was waiting would fail the same way.
    [_bell lock];
    [_waiting removeAllObjects], [_pending removeAllObjects];
    [_bell unlock];
    [self _say:^(id<MLServerDelegate> d) { [d server:self failed:error]; }];
    return NO;
}

// What the server said, when it said something.
- (NSString *)_words {
    const char *said = _imap && _imap->imap_response ? _imap->imap_response : NULL;
    return said && *said ? MLStringFromBytes([NSData dataWithBytes:said length:strlen(said)], nil) : @"";
}

- (BOOL)_check {
    NSString *print = @"", *why = MLWhyNotCertain(_imap->imap_stream, _account.host, _account.trusted, &print);
    if (!why) return YES;
    return [self _fail:MLErrorCertificate because:[NSString stringWithFormat:@"It is not certain that this is %@. %@", _account.host, why]
        more:@{ MLErrorPrint : print }];
}

// As far as it goes without saying who it is.
- (BOOL)_reach {
    [self _doing:[NSString stringWithFormat:@"Connecting to %@", _account.host]];
    _imap = mailimap_new(0, NULL);
    _deaf = NO;
    mailimap_set_timeout(_imap, 60);
    int code = mailimap_ssl_connect_with_callback(_imap, [_account.host UTF8String], _account.port, MLNamed, (void *)[_account.host UTF8String]);
    if (code != MAILIMAP_NO_ERROR_AUTHENTICATED && code != MAILIMAP_NO_ERROR_NON_AUTHENTICATED)
        return [self _fail:MLErrorNetwork because:[NSString stringWithFormat:@"%@ does not answer.", _account.host] more:nil];
    return [self _check];
}

- (BOOL)_connect {
    if (_imap) return YES;
    NSString *password = self.password;
    if (![password length]) return [self _fail:MLErrorPassword because:@"The password is missing." more:nil];
    if ([password isEqualToString:_refused]) return [self _fail:MLErrorPassword because:@"The server refused the name or the password." more:nil];
    if (![self _reach]) return NO;
    int code = mailimap_login(_imap, [_account.user UTF8String], [password UTF8String]);
    if (code == MAILIMAP_ERROR_LOGIN) {
        _refused = [password copy];
        NSString *said = [self _words];
        return [self _fail:MLErrorPassword because:[said length] ? [@"The server refused the name or the password: " stringByAppendingString:said]
            : @"The server refused the name or the password." more:nil];
    }
    if (code != MAILIMAP_NO_ERROR) return [self _fail:MLErrorNetwork because:@"The connection was lost while signing in." more:nil];
    // What it can do is known after signing in.
    struct mailimap_capability_data *can = NULL;
    if (mailimap_capability(_imap, &can) == MAILIMAP_NO_ERROR && can) mailimap_capability_data_free(can);
    return YES;
}

// A connection that slept for long is dead: it is tried again once.
- (BOOL)_try:(int (^)(void))work saying:(NSString *)what {
    for (int turn = 0; turn < 2; turn++) {
        BOOL was = _imap != NULL;
        if (![self _connect]) return NO;
        int code = work();
        if (code == MAILIMAP_NO_ERROR) return YES;
        BOOL lost = code == MAILIMAP_ERROR_STREAM || code == MAILIMAP_ERROR_PARSE || code == MAILIMAP_ERROR_FATAL;
        if (lost && was && !turn) { [self _close:NO]; continue; }
        NSString *said = lost ? @"The connection was lost." : [self _words];
        return [self _fail:lost ? MLErrorNetwork : MLErrorServer because:[NSString stringWithFormat:@"%@ %@", what, said] more:nil];
    }
    return NO;
}

// MARK: - Mailboxes

static NSString *UseOf(NSString *flag) {
    static NSDictionary *uses;
    if (!uses) uses = @{ @"drafts" : @"drafts", @"sent" : @"sent", @"trash" : @"trash", @"junk" : @"junk", @"archive" : @"archive", @"all" : @"all", @"flagged" : @"flagged" };
    return uses[[flag lowercaseString]];
}

- (void)readMailboxes { [self _later:^{ [self _readMailboxes]; } urgent:NO]; }

- (void)_readMailboxes {
    __block clist *list = NULL;
    if (![self _try:^{ return mailimap_list(self->_imap, "", "*", &list); } saying:@"The mailboxes could not be read."]) return;
    NSMutableArray *all = [NSMutableArray array];
    for (clistiter *i = clist_begin(list); i; i = clist_next(i)) {
        struct mailimap_mailbox_list *one = clist_content(i);
        NSString *path = @(one->mb_name);
        if (!path) continue;
        MLMailbox *box = [MLMailbox new];
        box.path = path;
        box.delimiter = one->mb_delimiter ? [NSString stringWithFormat:@"%c", one->mb_delimiter] : @"";
        box.canOpen = YES;
        if ([[path uppercaseString] isEqualToString:@"INBOX"]) box.use = @"inbox";
        if (one->mb_flag) {
            if (one->mb_flag->mbf_type == MAILIMAP_MBX_LIST_FLAGS_SFLAG && one->mb_flag->mbf_sflag == MAILIMAP_MBX_LIST_SFLAG_NOSELECT) box.canOpen = NO;
            if (one->mb_flag->mbf_oflags) for (clistiter *k = clist_begin(one->mb_flag->mbf_oflags); k; k = clist_next(k)) {
                struct mailimap_mbx_list_oflag *f = clist_content(k);
                if (f->of_type != MAILIMAP_MBX_LIST_OFLAG_FLAG_EXT || !f->of_flag_ext) continue;
                NSString *flag = [@(f->of_flag_ext) stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\\"]];
                if ([[flag lowercaseString] isEqualToString:@"nonexistent"]) box.canOpen = NO;
                if (!box.use) box.use = UseOf(flag);
            }
        }
        [all addObject:box];
    }
    mailimap_list_result_free(list);
    if (![all count]) return;
    // Some do not say what each one is for: then their names tell it.
    NSDictionary *usual = @{ @"trash" : @[ @"trash", @"deleted messages", @"deleted items", @"deleted" ], @"sent" : @[ @"sent", @"sent messages", @"sent items" ],
        @"drafts" : @[ @"drafts" ], @"junk" : @[ @"junk", @"spam", @"junk e-mail", @"bulk mail" ], @"archive" : @[ @"archive" ] };
    for (NSString *use in usual) {
        if ([[all valueForKey:@"use"] containsObject:use]) continue;
        MLMailbox *found = nil;
        for (NSString *name in usual[use]) for (MLMailbox *box in all) {
            NSString *path = [box.path lowercaseString], *inside = [NSString stringWithFormat:@"inbox%@%@", box.delimiter, name];
            if (!found && !box.use && box.canOpen && ([path isEqualToString:name] || [path isEqualToString:inside])) found = box;
        }
        found.use = use;
    }
    // First those of every day, and then the others by their names.
    NSArray *order = @[ @"inbox", @"flagged", @"drafts", @"sent", @"archive", @"all", @"junk", @"trash" ];
    [all sortUsingComparator:^NSComparisonResult(MLMailbox *a, MLMailbox *b) {
        NSUInteger x = a.use ? [order indexOfObject:a.use] : 99, y = b.use ? [order indexOfObject:b.use] : 99;
        if (x != y) return x < y ? NSOrderedAscending : NSOrderedDescending;
        return [MLMailboxName(a.path) localizedCaseInsensitiveCompare:MLMailboxName(b.path)];
    }];
    [_store setMailboxes:all];
    [self _say:^(id<MLServerDelegate> d) { [d serverChangedMailboxes:self]; }];
}

// MARK: - Changes

- (NSUInteger)changes { [_bell lock]; NSUInteger n = _changes; [_bell unlock]; return n; }

// To change it, and only if its numbers are still those that the person saw.
- (BOOL)_select:(NSString *)path validity:(unsigned)validity {
    if (![self _try:^{
        self->_open = nil;
        return mailimap_select(self->_imap, [path UTF8String]);
    } saying:[NSString stringWithFormat:@"%@ could not be opened.", MLMailboxName(path)]]) return NO;
    if (!_imap->imap_selection_info || _imap->imap_selection_info->sel_uidvalidity != validity)
        return [self _fail:MLErrorServer because:[NSString stringWithFormat:@"%@ is not the same as before in the server, and nothing was done.", MLMailboxName(path)] more:nil];
    MLMailbox *box = [_store mailboxAtPath:path];
    if (!box) return NO;
    _open = [path copy], _box = box;
    return YES;
}

static struct mailimap_flag *Flag(MLMark mark) {
    return mark == MLMarkRead ? mailimap_flag_new_seen() : mark == MLMarkFlagged ? mailimap_flag_new_flagged() : mark == MLMarkAnswered ? mailimap_flag_new_answered() : mailimap_flag_new_deleted();
}

- (int)_store:(MLMark)mark as:(BOOL)on in:(struct mailimap_set *)set {
    struct mailimap_flag_list *flags = mailimap_flag_list_new_empty();
    mailimap_flag_list_add(flags, Flag(mark));
    struct mailimap_store_att_flags *what = on ? mailimap_store_att_flags_new_add_flags_silent(flags) : mailimap_store_att_flags_new_remove_flags_silent(flags);
    int code = mailimap_uid_store(_imap, set, what);
    mailimap_store_att_flags_free(what);
    return code;
}

// Never a plain EXPUNGE: it would also take those that somebody else marked. Without UIDPLUS they stay marked, and are not shown.
- (int)_erase:(struct mailimap_set *)set {
    int code = [self _store:MLMarkDeleted as:YES in:set];
    return code == MAILIMAP_NO_ERROR && mailimap_has_uidplus(_imap) ? mailimap_uid_expunge(_imap, set) : code;
}

// By parts, as long as it goes well; what stays in left was not done.
- (void)_all:(NSMutableIndexSet *)left there:(int (^)(struct mailimap_set *))there then:(void (^)(NSIndexSet *some))then {
    while ([left count]) {
        NSMutableIndexSet *some = [NSMutableIndexSet indexSet];
        for (NSUInteger uid = [left firstIndex]; uid != NSNotFound && [some count] < 200; uid = [left indexGreaterThanIndex:uid]) [some addIndex:uid];
        struct mailimap_set *set = mailimap_set_new_empty();
        [some enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) { mailimap_set_add_interval(set, r.location, NSMaxRange(r) - 1); }];
        int code = there(set);
        mailimap_set_free(set);
        if (code != MAILIMAP_NO_ERROR) {
            BOOL lost = code == MAILIMAP_ERROR_STREAM || code == MAILIMAP_ERROR_PARSE || code == MAILIMAP_ERROR_FATAL || code == MAILIMAP_ERROR_BAD_STATE;
            NSString *said = lost ? @"The connection was lost." : [self _words];
            [self _fail:lost ? MLErrorNetwork : MLErrorServer because:[said length] ? said : @"The server refused it." more:nil];
            return;
        }
        then(some);
        [left removeIndexes:some];
    }
}

// here: it is seen already. there: in the server; none is asked for twice. what: nil for those that matter less.
- (void)_change:(NSIndexSet *)uids of:(MLMailbox *)box mark:(MLMark)mark as:(BOOL)on doing:(NSString *)doing couldNot:(NSString *)what
    there:(int (^)(struct mailimap_set *))there then:(void (^)(void))then {
    // Only those that change.
    uids = [_store setMark:mark to:on of:uids in:box];
    if ([uids count]) [self _apply:uids of:box validity:box.validity mark:mark as:on doing:doing couldNot:what there:there then:then];
}

- (void)_apply:(NSIndexSet *)uids of:(MLMailbox *)box validity:(unsigned)validity mark:(MLMark)mark as:(BOOL)on doing:(NSString *)doing couldNot:(NSString *)what
    there:(int (^)(struct mailimap_set *))there then:(void (^)(void))then {
    NSString *path = box.path;
    [_bell lock]; _changes++; [_bell unlock];
    [self _later:^{
        NSMutableIndexSet *left = [uids mutableCopy];
        [self _doing:doing];
        self->_why = nil;
        if ([self _select:path validity:validity]) [self _all:left there:there then:^(NSIndexSet *some) {
            // Again: the mailbox may have been read meanwhile.
            if (mark == MLMarkDeleted) [self->_store removeUids:some from:box]; else [self->_store setMark:mark to:on of:some in:box];
        }];
        if ([left count]) {
            [self->_store setMark:mark to:!on of:left in:box];
            NSString *why = [self->_why localizedDescription] ?: @"";
            NSInteger kind = [self->_why code];
            if (what) [self _say:^(id<MLServerDelegate> d) { [d server:self couldNot:what because:why]; }];
            // What the server has in the end is asked to it, unless it does not let in.
            if (kind != MLErrorPassword && kind != MLErrorCertificate) [self readMailbox:path];
        }
        [self->_bell lock]; self->_changes--; [self->_bell unlock];
        [self _changed:path];
        if (![left count] && then) then();
    } urgent:YES];
}

- (void)mark:(MLMark)mark as:(BOOL)on messages:(NSIndexSet *)uids of:(NSString *)path {
    MLMailbox *box = [_store mailboxAtPath:path];
    if (box) [self _change:uids of:box mark:mark as:on doing:@"Marking" couldNot:nil there:^(struct mailimap_set *set) { return [self _store:mark as:on in:set]; } then:nil];
}

// The numbers that the server says that they have now, unless they make no sense.
static NSArray *Numbers(struct mailimap_set *set, NSUInteger most) {
    NSMutableArray *all = [NSMutableArray array];
    for (clistiter *i = set ? clist_begin(set->set_list) : NULL; i; i = clist_next(i)) {
        struct mailimap_set_item *r = clist_content(i);
        unsigned a = MIN(r->set_first, r->set_last), b = MAX(r->set_first, r->set_last);
        if (!a || b - a >= most || [all count] + (b - a) >= most) return nil;
        for (NSUInteger uid = a; uid <= b; uid++) [all addObject:@(uid)];
    }
    return all;
}
// The two lists go in the same order.
static void Note(MLMove *move, unsigned validity, struct mailimap_set *before, struct mailimap_set *after, NSUInteger most) {
    NSArray *old = Numbers(before, most), *new = Numbers(after, most);
    if (![new count] || [old count] != [new count] || !validity || (move.validity && move.validity != validity)) { move.lost = YES; return; }
    move.validity = validity;
    [old enumerateObjectsUsingBlock:^(id uid, NSUInteger i, BOOL *stop) { move.there[uid] = new[i]; }];
}

- (int)_move:(struct mailimap_set *)set as:(MLMove *)move {
    const char *to = [move.to UTF8String];
    uint32_t validity = 0;
    struct mailimap_set *before = NULL, *after = NULL;
    BOOL whole = mailimap_has_extension(_imap, "MOVE");
    int code = whole ? mailimap_uidplus_uid_move(_imap, set, to, &validity, &before, &after) : mailimap_uidplus_uid_copy(_imap, set, to, &validity, &before, &after);
    // First they are there, and only then they go from here.
    if (code == MAILIMAP_NO_ERROR && !whole) code = [self _erase:set];
    NSUInteger most = 0;
    for (clistiter *i = clist_begin(set->set_list); i; i = clist_next(i)) { struct mailimap_set_item *r = clist_content(i); most += r->set_last - r->set_first + 1; }
    if (code == MAILIMAP_NO_ERROR) Note(move, validity, before, after, most);
    if (before) mailimap_set_free(before);
    if (after) mailimap_set_free(after);
    return code;
}

// It may have gone and come back since then, and then it has another. They only grow.
- (NSNumber *)_now:(NSNumber *)uid in:(NSString *)path {
    for (NSNumber *next; (next = _renamed[path][uid]) && [next compare:uid] == NSOrderedDescending;) uid = next;
    return uid;
}

- (MLMove *)undoMove:(MLMove *)move {
    MLMove *back = [MLMove new];
    back.from = move.to, back.to = move.from, back.keys = move.keys;
    if ([[_store mailboxAtPath:back.to].use isEqualToString:@"inbox"]) [_store noteBrought:back.keys];
    [_bell lock]; _changes++; [_bell unlock];
    // By then the first one ended, well or badly.
    [self _later:^{
        NSMutableIndexSet *left = [NSMutableIndexSet indexSet];
        for (NSNumber *uid in [move.there allValues]) [left addIndex:[[self _now:uid in:move.to] unsignedLongValue]];
        NSUInteger all = [left count];
        NSString *why = move.lost ? @"The server did not say where it left them." : ![left count] ? @"They had not been moved." : nil;
        MLMailbox *box = [self->_store mailboxAtPath:move.to];
        self->_why = nil;
        if ([left count]) {
            [self _doing:[NSString stringWithFormat:@"Bringing back to %@", MLMailboxName(move.from)]];
            if (box && [self _select:move.to validity:move.validity]) [self _all:left there:^(struct mailimap_set *set) { return [self _move:set as:back]; }
                then:^(NSIndexSet *some) { [self->_store removeUids:some from:box]; }];
            if ([left count]) why = [self->_why localizedDescription] ?: @"The mailbox is not there.";
            else if (![back.there count]) why = @"They are not there any more.";
            else if (!back.lost && [back.there count] < all) why = [NSString stringWithFormat:@"%lu of them are not there any more.", (unsigned long)(all - [back.there count])];
        }
        NSMutableIndexSet *uids = [NSMutableIndexSet indexSet];
        for (NSNumber *uid in [back.there allValues]) [uids addIndex:[uid unsignedLongValue]];
        // For the moves of before this one.
        if (!self->_renamed[move.from]) self->_renamed[move.from] = [NSMutableDictionary dictionary];
        for (NSNumber *uid in move.there) {
            NSNumber *now = back.there[[self _now:move.there[uid] in:move.to]];
            if (now) self->_renamed[move.from][uid] = now;
        }
        if (why) [self _say:^(id<MLServerDelegate> d) { [d server:self couldNot:@"brought back" because:why]; }];
        if ([uids count]) [self _say:^(id<MLServerDelegate> d) { [d server:self left:uids in:move.from]; }];
        NSInteger kind = [self->_why code];
        if (kind != MLErrorPassword && kind != MLErrorCertificate) {
            [self readMailbox:move.from];
            if (box.validity) [self readMailbox:move.to];
        }
        [self->_bell lock]; self->_changes--; [self->_bell unlock];
        [self _changed:move.to];
    } urgent:YES];
    return back;
}

- (MLMove *)moveMessages:(NSIndexSet *)uids of:(NSString *)path to:(NSString *)other {
    MLMailbox *box = [_store mailboxAtPath:path], *to = [_store mailboxAtPath:other];
    if (!box || !to || !to.canOpen || [path isEqualToString:other]) return nil;
    MLMove *move = [MLMove new];
    move.from = path, move.to = other, move.keys = [_store keysOf:uids in:box];
    if ([to.use isEqualToString:@"inbox"]) [_store noteBrought:move.keys];
    [self _change:uids of:box mark:MLMarkDeleted as:YES doing:[NSString stringWithFormat:@"Moving to %@", MLMailboxName(other)] couldNot:@"moved" there:^(struct mailimap_set *set) { return [self _move:set as:move]; } then:^{
        // Its number of new ones, if it is one of those that show it.
        if (to.validity && ![@[ @"all", @"trash", @"junk", @"sent" ] containsObject:to.use ?: @""]) [self readMailbox:other];
    }];
    return move;
}

- (void)eraseMessages:(NSIndexSet *)uids of:(NSString *)path {
    MLMailbox *box = [_store mailboxAtPath:path];
    if (box) [self _change:uids of:box mark:MLMarkDeleted as:YES doing:@"Deleting" couldNot:@"deleted" there:^(struct mailimap_set *set) { return [self _erase:set]; } then:nil];
}

- (void)lookAtAllOf:(NSString *)path then:(void (^)(NSIndexSet *, unsigned))then {
    // After the changes that were ordered before: those that go to it are already there.
    [self _later:^{
        NSMutableIndexSet *uids = nil;
        unsigned validity = 0;
        [self _doing:[NSString stringWithFormat:@"Looking at %@", MLMailboxName(path)]];
        if ([self _open:path again:YES]) {
            unsigned exists = self->_imap->imap_selection_info ? self->_imap->imap_selection_info->sel_exists : 0;
            BOOL erases = mailimap_has_uidplus(self->_imap);
            validity = self->_box.validity;
            uids = [NSMutableIndexSet indexSet];
            if (exists) {
                clist *result = NULL;
                struct mailimap_set *set = mailimap_set_new_interval(1, 0);
                struct mailimap_fetch_type *type = Wanted(Marks);
                int code = mailimap_fetch(self->_imap, set, type, &result);
                mailimap_set_free(set), mailimap_fetch_type_free(type);
                if (code != MAILIMAP_NO_ERROR) { uids = nil; [self _fail:MLErrorNetwork because:[NSString stringWithFormat:@"%@ could not be read.", MLMailboxName(path)] more:nil]; }
                else {
                    // Without UIDPLUS those that were erased are still there, and are not shown.
                    for (MLSummary *m in Summaries(result)) if (erases || !m.isDeleted) [uids addIndex:m.uid];
                    mailimap_fetch_list_free(result);
                }
            }
        }
        [self _say:^(id<MLServerDelegate> d) { then(uids, validity); }];
    } urgent:YES];
}

- (void)eraseAll:(NSIndexSet *)uids of:(NSString *)path validity:(unsigned)validity {
    MLMailbox *box = [_store mailboxAtPath:path];
    if (!box || ![uids count]) return;
    if (box.validity == validity) [_store setMark:MLMarkDeleted to:YES of:uids in:box];
    [self _apply:[uids copy] of:box validity:validity mark:MLMarkDeleted as:YES doing:[@"Emptying " stringByAppendingString:MLMailboxName(path)] couldNot:@"deleted"
        there:^(struct mailimap_set *set) { return [self _erase:set]; } then:nil];
}

// MARK: - The messages of one

- (BOOL)_open:(NSString *)path again:(BOOL)again {
    if (_imap && !again && [_open isEqualToString:path]) return YES;
    MLMailbox *box = [_store mailboxAtPath:path];
    if (!box || !box.canOpen) return NO;
    if (![self _try:^{
        self->_open = nil;
        return mailimap_examine(self->_imap, [path UTF8String]);
    } saying:[NSString stringWithFormat:@"%@ could not be opened.", MLMailboxName(path)]]) return NO;
    unsigned validity = _imap->imap_selection_info ? _imap->imap_selection_info->sel_uidvalidity : 0;
    if (box.validity && box.validity != validity) [_store empty:box];
    if (box.validity != validity) { box.validity = validity; [_store saveStateOf:box]; }
    _open = [path copy], _box = box;
    return YES;
}

// Its marks, its size and some lines of its headers.
typedef enum { Marks, Headers, Answers } Want;
static struct mailimap_fetch_type *Wanted(Want want) {
    struct mailimap_fetch_type *type = mailimap_fetch_type_new_fetch_att_list_empty();
    mailimap_fetch_type_new_fetch_att_list_add(type, mailimap_fetch_att_new_uid());
    mailimap_fetch_type_new_fetch_att_list_add(type, mailimap_fetch_att_new_flags());
    if (want == Marks) return type;
    if (want == Headers) {
        mailimap_fetch_type_new_fetch_att_list_add(type, mailimap_fetch_att_new_rfc822_size());
        mailimap_fetch_type_new_fetch_att_list_add(type, mailimap_fetch_att_new_internaldate());
    }
    clist *names = clist_new();
    static const char *const those[] = { "References", "In-Reply-To", "From", "To", "Subject", "Date", "Message-ID", "Content-Type" };
    for (int i = 0; i < (want == Headers ? 8 : 2); i++) clist_append(names, strdup(those[i]));
    struct mailimap_section *section = mailimap_section_new_header_fields(mailimap_header_list_new(names));
    mailimap_fetch_type_new_fetch_att_list_add(type, mailimap_fetch_att_new_body_peek_section(section));
    return type;
}

static NSArray *Summaries(clist *result) {
    NSMutableArray *all = [NSMutableArray array];
    for (clistiter *i = result ? clist_begin(result) : NULL; i; i = clist_next(i)) {
        struct mailimap_msg_att *att = clist_content(i);
        MLSummary *m = [MLSummary new];
        NSDictionary *headers = nil;
        NSTimeInterval arrived = 0;
        for (clistiter *k = clist_begin(att->att_list); k; k = clist_next(k)) {
            struct mailimap_msg_att_item *item = clist_content(k);
            if (item->att_type == MAILIMAP_MSG_ATT_ITEM_DYNAMIC && item->att_data.att_dyn && item->att_data.att_dyn->att_list) {
                for (clistiter *f = clist_begin(item->att_data.att_dyn->att_list); f; f = clist_next(f)) {
                    struct mailimap_flag_fetch *flag = clist_content(f);
                    if (flag->fl_type != MAILIMAP_FLAG_FETCH_OTHER || !flag->fl_flag) continue;
                    switch (flag->fl_flag->fl_type) {
                        case MAILIMAP_FLAG_SEEN: m.isRead = YES; break;
                        case MAILIMAP_FLAG_FLAGGED: m.isFlagged = YES; break;
                        case MAILIMAP_FLAG_ANSWERED: m.isAnswered = YES; break;
                        case MAILIMAP_FLAG_DELETED: m.isDeleted = YES; break;
                    }
                }
            } else if (item->att_type == MAILIMAP_MSG_ATT_ITEM_STATIC && item->att_data.att_static) {
                struct mailimap_msg_att_static *s = item->att_data.att_static;
                if (s->att_type == MAILIMAP_MSG_ATT_UID) m.uid = s->att_data.att_uid;
                else if (s->att_type == MAILIMAP_MSG_ATT_RFC822_SIZE) m.size = s->att_data.att_rfc822_size;
                else if (s->att_type == MAILIMAP_MSG_ATT_INTERNALDATE && s->att_data.att_internal_date) {
                    struct mailimap_date_time *d = s->att_data.att_internal_date;
                    struct tm t = { .tm_mday = d->dt_day, .tm_mon = d->dt_month - 1, .tm_year = d->dt_year - 1900, .tm_hour = d->dt_hour, .tm_min = d->dt_min, .tm_sec = d->dt_sec };
                    arrived = timegm(&t) - (d->dt_zone / 100 * 60 + d->dt_zone % 100) * 60;
                } else if (s->att_type == MAILIMAP_MSG_ATT_BODY_SECTION && s->att_data.att_body_section && s->att_data.att_body_section->sec_body_part)
                    headers = MLHeaders([NSData dataWithBytes:s->att_data.att_body_section->sec_body_part length:s->att_data.att_body_section->sec_length]);
            }
        }
        if (!m.uid) continue;
        if (headers) {
            NSString *(^text)(NSString *) = ^(NSString *name) { return headers[name] ? MLDecodedHeader(headers[name]) : @""; };
            m.references = MLReferences(text(@"references"), text(@"in-reply-to"));
            m.from = MLShortAddress(headers[@"from"]), m.to = MLShortAddress(headers[@"to"]);
            m.subject = headers[@"subject"] ? MLDecodedHeader(headers[@"subject"]) : @"";
            m.identifier = headers[@"message-id"] ? MLDecodedHeader(headers[@"message-id"]) : @"";
            // That of the sender, unless it is missing or comes from the future.
            NSTimeInterval sent = headers[@"date"] ? MLDateOfHeader(MLDecodedHeader(headers[@"date"])) : 0;
            m.date = sent && (!arrived || sent < arrived + 86400) ? sent : arrived;
            m.hasParts = [[MLDecodedHeader(headers[@"content-type"] ?: [NSData data]) lowercaseString] hasPrefix:@"multipart/mixed"];
        }
        [all addObject:m];
    }
    return all;
}

- (void)_changed:(NSString *)path { [self _say:^(id<MLServerDelegate> d) { [d server:self changedMailbox:path]; }]; }

- (void)readMailbox:(NSString *)path {
    [_bell lock];
    BOOL waits = [_pending containsObject:path];
    if (!waits) [_pending addObject:path];
    [_bell unlock];
    if (!waits) [self _later:^{ [self _readMailbox:path]; } urgent:NO];
}
- (void)_done:(NSString *)path { [_bell lock]; [_pending removeObject:path]; [_bell unlock]; }

- (void)_readMailbox:(NSString *)path {
    NSString *name = MLMailboxName(path);
    if (![self _open:path again:YES]) { [self _done:path]; return; }
    [self _doing:[NSString stringWithFormat:@"Looking at %@", name]];
    MLMailbox *box = _box;
    unsigned exists = _imap->imap_selection_info->sel_exists;
    if ([box.use isEqualToString:@"inbox"]) _exists = exists, _next = _imap->imap_selection_info->sel_uidnext;
    NSIndexSet *had = [_store uidsIn:box];
    // All the numbers and their marks: that says what is new, what is gone and what changed.
    __block clist *result = NULL;
    NSMutableIndexSet *now = [NSMutableIndexSet indexSet];
    if (exists) {
        struct mailimap_set *set = mailimap_set_new_interval(1, 0);
        struct mailimap_fetch_type *type = Wanted(Marks);
        int code = mailimap_fetch(_imap, set, type, &result);
        mailimap_set_free(set), mailimap_fetch_type_free(type);
        if (code != MAILIMAP_NO_ERROR) { [self _done:path]; [self _fail:MLErrorNetwork because:[NSString stringWithFormat:@"%@ could not be read.", name] more:nil]; return; }
        NSArray *marks = Summaries(result);
        mailimap_fetch_list_free(result);
        for (MLSummary *m in marks) [now addIndex:m.uid];
        // Fewer than there are: the answer is not whole, and nothing is forgotten because of it.
        if ([now count] < exists) { [self _done:path]; [self _fail:MLErrorServer because:[NSString stringWithFormat:@"%@ came incomplete.", name] more:nil]; return; }
        [_store setMarks:marks in:box];
    }
    NSMutableIndexSet *gone = [had mutableCopy], *fresh = [now mutableCopy];
    [gone removeIndexes:now], [fresh removeIndexes:had];
    if ([gone count]) [_store removeUids:gone from:box];
    [self _changed:path];
    if (![fresh count]) [self _arrivedIn:path];
    [self _readSome:fresh of:path all:[fresh count]];
}

// The newest first and by parts: between two of them goes what the person asks for.
- (void)_readSome:(NSMutableIndexSet *)left of:(NSString *)path all:(NSUInteger)all {
    if (![left count]) { [self _done:path]; return; }
    if (![self _open:path again:NO]) { [self _done:path]; return; }
    [self _doing:[NSString stringWithFormat:@"%@: %lu of %lu", MLMailboxName(path), (unsigned long)(all - [left count]), (unsigned long)all]];
    struct mailimap_set *set = mailimap_set_new_empty();
    NSMutableIndexSet *some = [NSMutableIndexSet indexSet];
    for (int i = 0; i < 200 && [left count]; i++) { NSUInteger uid = [left lastIndex]; [some addIndex:uid], [left removeIndex:uid]; }
    [some enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) { mailimap_set_add_interval(set, r.location, NSMaxRange(r) - 1); }];
    struct mailimap_fetch_type *type = Wanted(Headers);
    clist *result = NULL;
    int code = mailimap_uid_fetch(_imap, set, type, &result);
    mailimap_set_free(set), mailimap_fetch_type_free(type);
    if (code != MAILIMAP_NO_ERROR) { [self _done:path]; [self _fail:MLErrorNetwork because:[NSString stringWithFormat:@"%@ could not be read.", MLMailboxName(path)] more:nil]; return; }
    [_store addSummaries:Summaries(result) to:_box];
    mailimap_fetch_list_free(result);
    [self _changed:path];
    if ([left count]) [self _later:^{ [self _readSome:left of:path all:all]; } urgent:NO];
    else { [self _done:path]; [self _arrivedIn:path]; }
}

- (void)readReferencesOf:(NSString *)path {
    NSString *name = [@"answers " stringByAppendingString:path];
    [_bell lock];
    BOOL waits = [_pending containsObject:name];
    if (!waits) [_pending addObject:name];
    [_bell unlock];
    if (!waits) [self _later:^{
        MLMailbox *box = [self->_store mailboxAtPath:path];
        NSMutableIndexSet *left = box ? [[self->_store uidsWithoutReferencesIn:box] mutableCopy] : nil;
        [self _readReferences:left of:path all:[left count]];
    } urgent:NO];
}

- (void)_readReferences:(NSMutableIndexSet *)left of:(NSString *)path all:(NSUInteger)all {
    NSString *name = [@"answers " stringByAppendingString:path];
    if (![left count] || ![self _open:path again:NO]) { [self _done:name]; return; }
    [self _doing:[NSString stringWithFormat:@"Conversations of %@: %lu of %lu", MLMailboxName(path), (unsigned long)(all - [left count]), (unsigned long)all]];
    struct mailimap_set *set = mailimap_set_new_empty();
    NSMutableIndexSet *some = [NSMutableIndexSet indexSet];
    for (int i = 0; i < 500 && [left count]; i++) { NSUInteger uid = [left lastIndex]; [some addIndex:uid], [left removeIndex:uid]; }
    [some enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) { mailimap_set_add_interval(set, r.location, NSMaxRange(r) - 1); }];
    struct mailimap_fetch_type *type = Wanted(Answers);
    clist *result = NULL;
    int code = mailimap_uid_fetch(_imap, set, type, &result);
    mailimap_set_free(set), mailimap_fetch_type_free(type);
    if (code != MAILIMAP_NO_ERROR) { [self _done:name]; [self _fail:MLErrorNetwork because:[NSString stringWithFormat:@"%@ could not be read.", MLMailboxName(path)] more:nil]; return; }
    NSMutableArray *known = [NSMutableArray array];
    for (MLSummary *m in Summaries(result)) if (m.references) [known addObject:m];
    mailimap_fetch_list_free(result);
    [_store setReferences:known in:_box];
    [self _changed:path];
    if ([left count]) [self _later:^{ [self _readReferences:left of:path all:all]; } urgent:NO];
    else [self _done:name];
}

// MARK: - To look for something

static struct mailimap_search_key *Or(struct mailimap_search_key *a, struct mailimap_search_key *b) { return mailimap_search_key_new_or(a, b); }

- (NSIndexSet *)_search:(NSArray *)words in:(NSString *)path {
    BOOL plain = YES;
    for (NSString *w in words) plain = plain && [w canBeConvertedToEncoding:NSASCIIStringEncoding];
    __block clist *result = NULL;
    BOOL ok = [self _try:^{
        // If it connected again it has none open.
        if (![self->_open isEqualToString:path]) {
            int code = mailimap_examine(self->_imap, [path UTF8String]);
            if (code != MAILIMAP_NO_ERROR) return code;
            self->_open = [path copy], self->_box = [self->_store mailboxAtPath:path];
        }
        struct mailimap_search_key *all = mailimap_search_key_new_multiple_empty();
        for (NSString *w in words) {
            const char *s = [w UTF8String];
            mailimap_search_key_multiple_add(all, Or(mailimap_search_key_new_body(strdup(s)), Or(mailimap_search_key_new_subject(strdup(s)),
                Or(mailimap_search_key_new_from(strdup(s)), Or(mailimap_search_key_new_to(strdup(s)), mailimap_search_key_new_cc(strdup(s)))))));
        }
        // Some look at all the messages one by one, and say nothing meanwhile.
        mailstream_low *low = mailstream_get_low(self->_imap->imap_stream);
        mailstream_low_set_timeout(low, 180);
        BOOL whole = mailimap_has_extension(self->_imap, "LITERAL+") || mailimap_has_extension(self->_imap, "LITERAL-");
        int code = plain ? mailimap_uid_search(self->_imap, NULL, all, &result)
            : whole ? mailimap_uid_search_literalplus(self->_imap, "UTF-8", all, &result) : mailimap_uid_search(self->_imap, "UTF-8", all, &result);
        mailstream_low_set_timeout(low, 60);
        mailimap_search_key_free(all);
        return code;
    } saying:@"The server could not look inside the messages."];
    if (!ok) return nil;
    NSMutableIndexSet *uids = [NSMutableIndexSet indexSet];
    for (clistiter *i = result ? clist_begin(result) : NULL; i; i = clist_next(i)) [uids addIndex:*(uint32_t *)clist_content(i)];
    if (result) mailimap_search_result_free(result);
    return uids;
}

- (void)search:(NSString *)written in:(NSString *)path then:(void (^)(NSIndexSet *))then {
    NSMutableCharacterSet *edges = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
    [edges formUnionWithCharacterSet:[NSCharacterSet controlCharacterSet]];
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *w in [[written precomposedStringWithCanonicalMapping] componentsSeparatedByCharactersInSet:edges]) if ([w length] && [words count] < 10) [words addObject:w];
    [_bell lock];
    NSUInteger turn = ++_searches;
    [_bell unlock];
    if (![words count]) return;
    [self _later:^{
        [self->_bell lock];
        BOOL old = turn != self->_searches;
        [self->_bell unlock];
        if (old) return;
        [self _doing:@"Looking inside the messages"];
        NSIndexSet *uids = [self _search:words in:path];
        [self _say:^(id<MLServerDelegate> d) { then(uids); }];
    } urgent:YES];
}

// MARK: - To know it at once

// The server says by itself what happens in the inbox (IDLE), until there is something to do. Nobody asked for it: when it
// cannot be, nothing is said, and the mail is looked at from time to time as always.
- (void)_listen {
    NSString *path = nil;
    for (MLMailbox *box in [_store mailboxes]) if ([box.use isEqualToString:@"inbox"] && box.canOpen) path = box.path;
    if (!path || !mailimap_has_idle(_imap)) { _deaf = YES; return; }
    _open = nil;
    if (mailimap_examine(_imap, [path UTF8String]) != MAILIMAP_NO_ERROR || !_imap->imap_selection_info) { [self _gone:path]; return; }
    // What came since it was read would not be told.
    if (_imap->imap_selection_info->sel_exists != _exists || _imap->imap_selection_info->sel_uidnext != _next) { [self readMailbox:path]; return; }
    int code = mailimap_idle(_imap);
    if (code == MAILIMAP_ERROR_STREAM || code == MAILIMAP_ERROR_PARSE) { [self _gone:path]; return; }
    if (code != MAILIMAP_NO_ERROR) { _deaf = YES; return; }
    mailstream *stream = _imap->imap_stream;
    MMAPString *line = mmap_string_new("");
    BOOL lost = NO, news = NO;
    while (!lost && !news) {
        if (!stream->read_buffer_len) {
            struct pollfd from[2] = { { .fd = mailimap_idle_get_fd(_imap), .events = POLLIN }, { .fd = _wake[0], .events = POLLIN } };
            // The servers tire after half an hour.
            int n = poll(from, 2, 20 * 60 * 1000);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0 || from[1].revents) break;
        }
        const char *said = mailstream_read_line_remove_eol(stream, line);
        // Some only say that they are still there.
        if (!said || !strncasecmp(said, "* BYE", 5)) lost = YES;
        else news = !strncmp(said, "* ", 2) && strncasecmp(said, "* OK", 4);
    }
    mmap_string_free(line);
    // The computer may have slept, or changed its network: the person does not wait a minute to know it.
    mailstream_low_set_timeout(mailstream_get_low(stream), 15);
    if (lost || mailimap_idle_done(_imap) != MAILIMAP_NO_ERROR) { [self _gone:path]; return; }
    mailstream_low_set_timeout(mailstream_get_low(stream), 60);
    if (news) [self readMailbox:path];
}

// It connects again, but not one time after another.
- (void)_gone:(NSString *)path {
    [self _close:NO];
    time_t now = time(NULL);
    if (now - _gone < 60) return;
    _gone = now;
    [self readMailbox:path];
}

// MARK: - For the rules

- (NSDictionary *)_letters:(NSIndexSet *)uids of:(NSString *)path {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    NSMutableIndexSet *left = [uids mutableCopy];
    while ([left count]) {
        if (![self _open:path again:NO]) return nil;
        struct mailimap_set *set = mailimap_set_new_empty();
        for (int i = 0; i < 200 && [left count]; i++) { NSUInteger uid = [left firstIndex]; mailimap_set_add_single(set, uid), [left removeIndex:uid]; }
        clist *names = clist_new(), *result = NULL;
        static const char *const those[] = { "From", "To", "Cc", "Subject" };
        for (int i = 0; i < 4; i++) clist_append(names, strdup(those[i]));
        struct mailimap_fetch_type *type = mailimap_fetch_type_new_fetch_att_list_empty();
        mailimap_fetch_type_new_fetch_att_list_add(type, mailimap_fetch_att_new_uid());
        mailimap_fetch_type_new_fetch_att_list_add(type, mailimap_fetch_att_new_body_peek_section(mailimap_section_new_header_fields(mailimap_header_list_new(names))));
        int code = mailimap_uid_fetch(_imap, set, type, &result);
        mailimap_set_free(set), mailimap_fetch_type_free(type);
        if (code != MAILIMAP_NO_ERROR) { [self _fail:MLErrorNetwork because:[NSString stringWithFormat:@"%@ could not be read.", MLMailboxName(path)] more:nil]; return nil; }
        for (clistiter *i = result ? clist_begin(result) : NULL; i; i = clist_next(i)) {
            struct mailimap_msg_att *att = clist_content(i);
            unsigned uid = 0;
            NSData *raw = nil;
            for (clistiter *k = clist_begin(att->att_list); k; k = clist_next(k)) {
                struct mailimap_msg_att_item *item = clist_content(k);
                struct mailimap_msg_att_static *s = item->att_type == MAILIMAP_MSG_ATT_ITEM_STATIC ? item->att_data.att_static : NULL;
                if (s && s->att_type == MAILIMAP_MSG_ATT_UID) uid = s->att_data.att_uid;
                else if (s && s->att_type == MAILIMAP_MSG_ATT_BODY_SECTION && s->att_data.att_body_section && s->att_data.att_body_section->sec_body_part)
                    raw = [NSData dataWithBytes:s->att_data.att_body_section->sec_body_part length:s->att_data.att_body_section->sec_length];
            }
            if (uid && raw && [uids containsIndex:uid]) all[@(uid)] = [[MLLetter alloc] initWithHeaders:raw];
        }
        if (result) mailimap_fetch_list_free(result);
    }
    return all;
}

- (void)readLetters:(NSIndexSet *)uids of:(NSString *)path then:(void (^)(NSDictionary *))then {
    uids = [uids copy];
    [self _later:^{
        [self _doing:@"Looking at the messages"];
        NSDictionary *letters = [self _letters:uids of:path];
        [self _say:^(id<MLServerDelegate> d) { then(letters); }];
    } urgent:YES];
}

// Nobody asked for it: if it cannot be, nothing is said, and it is tried another day.
- (NSArray *)_receiversOf:(NSString *)path {
    if (![self _open:path again:YES]) return nil;
    unsigned exists = _imap->imap_selection_info->sel_exists;
    NSMutableArray *all = [NSMutableArray array];
    if (!exists) return all;
    clist *names = clist_new(), *result = NULL;
    static const char *const those[] = { "To", "Cc", "Date" };
    for (int i = 0; i < 3; i++) clist_append(names, strdup(those[i]));
    struct mailimap_set *set = mailimap_set_new_interval(exists > 500 ? exists - 499 : 1, exists);
    struct mailimap_fetch_type *type = mailimap_fetch_type_new_fetch_att(mailimap_fetch_att_new_body_peek_section(mailimap_section_new_header_fields(mailimap_header_list_new(names))));
    int code = mailimap_fetch(_imap, set, type, &result);
    mailimap_set_free(set), mailimap_fetch_type_free(type);
    if (code != MAILIMAP_NO_ERROR) return nil;
    for (clistiter *i = result ? clist_begin(result) : NULL; i; i = clist_next(i)) {
        struct mailimap_msg_att *att = clist_content(i);
        for (clistiter *k = clist_begin(att->att_list); k; k = clist_next(k)) {
            struct mailimap_msg_att_item *item = clist_content(k);
            struct mailimap_msg_att_static *s = item->att_type == MAILIMAP_MSG_ATT_ITEM_STATIC ? item->att_data.att_static : NULL;
            if (!s || s->att_type != MAILIMAP_MSG_ATT_BODY_SECTION || !s->att_data.att_body_section || !s->att_data.att_body_section->sec_body_part) continue;
            NSDictionary *headers = MLHeaders([NSData dataWithBytes:s->att_data.att_body_section->sec_body_part length:s->att_data.att_body_section->sec_length]);
            double date = headers[@"date"] ? MLDateOfHeader(MLDecodedHeader(headers[@"date"])) : 0;
            for (NSString *name in @[ @"to", @"cc" ]) for (NSDictionary *who in MLAddresses(headers[name]))
                [all addObject:@{ @"name" : who[@"name"], @"address" : who[@"address"], @"date" : @(date) }];
        }
    }
    if (result) mailimap_fetch_list_free(result);
    return all;
}

- (void)readReceiversOf:(NSString *)path then:(void (^)(NSArray *))then {
    [self _later:^{
        NSArray *people = [self _receiversOf:path];
        [self _say:^(id<MLServerDelegate> d) { then(people); }];
    } urgent:NO];
}

// With the mailbox read to the end. The first time only where it ends is noted: the rules are for what arrives from then on.
- (void)_arrivedIn:(NSString *)path {
    MLMailbox *box = [_store mailboxAtPath:path];
    if (![box.use isEqualToString:@"inbox"] || !box.validity) return;
    NSUInteger last = [[_store uidsIn:box] lastIndex];
    long long top = last == NSNotFound ? 0 : last;
    if (box.ruled < 0) { [_store setRuled:top of:box]; return; }
    if (top <= box.ruled) return;
    NSMutableIndexSet *new = [NSMutableIndexSet indexSet];
    for (MLSummary *m in [_store summariesIn:box after:box.ruled]) [new addIndex:m.uid];
    // If they cannot be seen now, they are still new the next time.
    NSDictionary *letters = [new count] && [self.account.rules count] ? [self _letters:new of:path] : @{};
    if (!letters) return;
    unsigned validity = box.validity;
    [self _say:^(id<MLServerDelegate> d) {
        // Again: it could have been read twice before this was told.
        MLMailbox *now = [self->_store mailboxAtPath:path];
        if (now.validity != validity || now.ruled < 0 || now.ruled >= top) return;
        NSMutableDictionary *good = [NSMutableDictionary dictionary];
        NSUInteger unread = 0;
        for (MLSummary *m in [self->_store summariesIn:now after:now.ruled]) {
            if (m.uid > top || [self->_store wasBrought:m]) continue;
            unread += !m.isRead && !m.isDeleted;
            if (letters[@(m.uid)]) good[@(m.uid)] = letters[@(m.uid)];
        }
        [self->_store setRuled:top of:now];
        if ([good count]) [d server:self arrived:good in:path];
        if (unread) [d server:self received:unread];
    }];
}

- (void)readMessage:(unsigned)uid of:(NSString *)path then:(void (^)(NSData *))then {
    [self _later:^{
        NSData *raw = [self _message:uid of:path];
        [self _say:^(id<MLServerDelegate> d) { then(raw); }];
    } urgent:YES];
}

- (NSData *)_message:(unsigned)uid of:(NSString *)path {
    MLMailbox *box = [_store mailboxAtPath:path];
    NSData *saved = box ? [_store messageWithUid:uid in:box] : nil;
    if (saved) return saved;
    if (![self _open:path again:NO]) return nil;
    [self _doing:@"Receiving the message"];
    __block clist *result = NULL;
    BOOL ok = [self _try:^{
        // If it connected again it has none open.
        if (![self->_open isEqualToString:path]) {
            int code = mailimap_examine(self->_imap, [path UTF8String]);
            if (code != MAILIMAP_NO_ERROR) return code;
            self->_open = [path copy], self->_box = box;
        }
        struct mailimap_set *set = mailimap_set_new_single(uid);
        struct mailimap_fetch_type *type = mailimap_fetch_type_new_fetch_att(mailimap_fetch_att_new_body_peek_section(mailimap_section_new(NULL)));
        int code = mailimap_uid_fetch(self->_imap, set, type, &result);
        mailimap_set_free(set), mailimap_fetch_type_free(type);
        return code;
    } saying:@"The message could not be received."];
    if (!ok) return nil;
    NSData *raw = nil;
    for (clistiter *i = result ? clist_begin(result) : NULL; i; i = clist_next(i)) {
        struct mailimap_msg_att *att = clist_content(i);
        for (clistiter *k = clist_begin(att->att_list); k; k = clist_next(k)) {
            struct mailimap_msg_att_item *item = clist_content(k);
            if (item->att_type != MAILIMAP_MSG_ATT_ITEM_STATIC || !item->att_data.att_static) continue;
            struct mailimap_msg_att_static *s = item->att_data.att_static;
            if (s->att_type == MAILIMAP_MSG_ATT_BODY_SECTION && s->att_data.att_body_section && s->att_data.att_body_section->sec_body_part)
                raw = [NSData dataWithBytes:s->att_data.att_body_section->sec_body_part length:s->att_data.att_body_section->sec_length];
        }
    }
    mailimap_fetch_list_free(result);
    if (raw) [_store saveMessage:raw uid:uid in:box];
    return raw;
}
@end
