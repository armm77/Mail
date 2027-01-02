// SPDX-License-Identifier: BSD-2-Clause
#import "MLWindow.h"
#import "MLMessage.h"
#import "MLPage.h"
#import "MLPictures.h"
#import "MLMovePanel.h"
#import "MLText.h"
#import "MLAddressBook.h"
#import "MLConversation.h"

// A line of the list of the left: an account, or a mailbox of it.
@interface MLRow : NSObject
@property (strong) MLServer *server;
@property (strong) MLMailbox *box;
@property (copy) NSString *title;
@end
@implementation MLRow
@end

@interface MLWindow () <MLPageOwner>
@end

// The keys that the list of messages does not want come here.
@interface MLKeys : NSResponder
@property (weak) MLWindow *owner;
@end
@implementation MLKeys
- (void)keyDown:(NSEvent *)event {
    NSString *keys = [event characters];
    unichar k = [keys length] ? [keys characterAtIndex:0] : 0;
    if ((k == NSDeleteCharacter || k == NSBackspaceCharacter || k == NSDeleteFunctionKey) && !([event modifierFlags] & (NSCommandKeyMask | NSControlKeyMask | NSAlternateKeyMask))) [_owner deleteMessages:nil];
    else [super keyDown:event];
}
@end

// Those that are dragged from the list to a mailbox.
static NSString *const Letters = @"MLMessagesPboardType";
static NSString *const Groups = @"GroupConversations";

// The answers of the person are in another mailbox, where the numbers are others: here they go over all of those of the one
// that is open. They are only to be seen: what is done to a conversation is not done to them.
static const NSUInteger Sent = (NSUInteger)1 << 32;
@interface MLAnswer : MLSummary
@end
@implementation MLAnswer
@end
static NSUInteger Key(MLSummary *m) { return [m isKindOfClass:[MLAnswer class]] ? Sent + m.uid : m.uid; }

@implementation MLWindow {
    // All the messages, and the lines of the list: without conversations they are the same.
    NSArray *_servers, *_rows, *_all, *_letters;
    // For each line, the conversation that it begins, or NSNull; and the lines that are inside of one.
    NSArray *_talks;
    NSIndexSet *_inside;
    // The messages of the conversations that are open.
    NSMutableIndexSet *_unfolded;
    // The accounts that were asked for what is in Sent.
    NSMutableSet *_asked;
    MLServer *_server;
    NSString *_path;
    // The one that is read, and all those that are chosen.
    NSUInteger _uid;
    NSIndexSet *_chosen;
    // Those that come back, to choose them when they are seen.
    NSIndexSet *_coming;
    // What was looked for in the server, and those that it found.
    NSString *_sought;
    NSIndexSet *_found;
    // The moves; and apart, what is written in the search, because AppKit forgets all of it on leaving a field.
    NSUndoManager *_moves, *_words;
    MLKeys *_keys;
    MLMessage *_message;
    BOOL _headers, _source, _plain, _pictures, _asking, _filling;
    // Where those written as a page are seen, over the words.
    MLPage *_page;
    NSString *_pointed;
    // What they do, and why they could not, until they try again.
    NSMutableDictionary *_doing, *_failed;
    // The mailbox of a rule that is not there.
    NSMutableDictionary *_missing;
}

- (instancetype)init {
    if ((self = [super init])) {
        _doing = [NSMutableDictionary dictionary], _failed = [NSMutableDictionary dictionary], _missing = [NSMutableDictionary dictionary];
        _moves = [NSUndoManager new], _words = [NSUndoManager new];
        [_moves setLevelsOfUndo:50];
        if (![NSBundle loadNibNamed:@"MailWindow" owner:self]) return nil;
        [window setReleasedWhenClosed:NO];
        [window setFrameAutosaveName:@"Mail"];
        [boxTable setAction:NULL];
        [messageTable setAllowsMultipleSelection:YES];
        NSTableColumn *names = [messageTable tableColumnWithIdentifier:@"from"];
        MLNameCell *cell = [[MLNameCell alloc] initTextCell:@""];
        [cell setFont:[[names dataCell] font]];
        [names setDataCell:cell];
        _unfolded = [NSMutableIndexSet indexSet], _asked = [NSMutableSet set];
        [boxTable registerForDraggedTypes:@[ Letters ]];
        [messageTable setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
        [messageTable setDraggingSourceOperationMask:NSDragOperationNone forLocal:NO];
        _keys = [MLKeys new];
        _keys.owner = self;
        [_keys setNextResponder:[messageTable nextResponder]];
        [messageTable setNextResponder:_keys];
        NSView *words = [textView enclosingScrollView];
        [words setAutoresizingMask:NSViewNotSizable];
        if ([MLPage isAvailable]) {
            _page = [[MLPage alloc] initWithFrame:[words frame]];
            [_page setAutoresizingMask:NSViewNotSizable];
            [_page setHidden:YES];
            _page.owner = self;
            [[words superview] addSubview:_page];
        }
        [headerView setPostsFrameChangedNotifications:YES];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_arrange) name:NSViewFrameDidChangeNotification object:headerView];
        [self _showMessage:nil];
    }
    return self;
}

// The message takes what the lines over it leave, and the line of what comes with it when there is one.
- (void)_arrange {
    NSSize all = [headerView bounds].size;
    CGFloat low = [partPopUp isHidden] ? 0 : 30;
    NSRect r = NSMakeRect(0, low, all.width, MAX(20, all.height - 82 - low));
    [[textView enclosingScrollView] setFrame:r];
    [_page setFrame:NSInsetRect(r, 2, 2)];
    [headerView setNeedsDisplay:YES];
    // The subject has what the other columns leave.
    CGFloat rest = NSWidth([[messageTable superview] bounds]);
    for (NSTableColumn *c in [messageTable tableColumns]) if (![[c identifier] isEqualToString:@"subject"]) rest -= [c width];
    [[messageTable tableColumnWithIdentifier:@"subject"] setWidth:MAX(120, rest)];
}

- (void)show { [window makeKeyAndOrderFront:nil]; }

- (void)setServers:(NSArray *)servers {
    _servers = [servers copy];
    for (MLServer *s in servers) s.delegate = self;
    if (_server && ![servers containsObject:_server]) { _server = nil, _path = nil, _all = _letters = _talks = nil, _uid = 0, _chosen = _coming = nil; [self _showMessage:nil]; [messageTable reloadData]; }
    // Those of an account that is not there any more cannot come back.
    [_moves removeAllActions];
    [_missing removeAllObjects];
    [self _fill];
}

// MARK: - The mailboxes

- (void)_fill {
    NSMutableArray *rows = [NSMutableArray array];
    NSInteger chosen = -1;
    for (MLServer *s in _servers) {
        MLRow *head = [MLRow new];
        head.server = s, head.title = s.account.name;
        [rows addObject:head];
        for (MLMailbox *box in [s.store mailboxes]) {
            // The place where Gmail puts its own is not a mailbox.
            if (!box.canOpen && [box.path hasPrefix:@"[G"]) continue;
            MLRow *row = [MLRow new];
            row.server = s, row.box = box, row.title = [@"  " stringByAppendingString:MLTitleOfMailbox(box)];
            if (s == _server && [box.path isEqualToString:_path]) chosen = [rows count];
            [rows addObject:row];
        }
    }
    _rows = rows;
    _filling = YES;
    [boxTable reloadData];
    if (chosen >= 0) [boxTable selectRowIndexes:[NSIndexSet indexSetWithIndex:chosen] byExtendingSelection:NO];
    else [boxTable deselectAll:nil];
    _filling = NO;
    [_owner windowCounts];
    // At first, the letters that arrive.
    if (chosen < 0 && !_server) for (MLRow *row in rows) if ([row.box.use isEqualToString:@"inbox"]) { [self _open:row]; [self _fill]; break; }
}

- (void)_open:(MLRow *)row {
    _server = row.server, _path = [row.box.path copy], _uid = 0, _chosen = _coming = nil;
    [searchField setStringValue:@""];
    [self _forget];
    [_unfolded removeAllIndexes];
    [self _showMessage:nil];
    [self _list];
    [messageTable scrollRowToVisible:0];
    [window setTitle:[NSString stringWithFormat:@"%@ — %@", [MLTitleOfMailbox(row.box) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]], row.server.account.name]];
    [_server readMailbox:_path];
    [self _askAnswers];
}

- (void)_list {
    MLMailbox *box = _path ? [_server.store mailboxAtPath:_path] : nil;
    _all = box ? [_server.store summariesIn:box matching:[self _wanted] or:_found] : @[];
    [self _arrangeLines];
    BOOL back = NO;
    if (_coming) for (MLSummary *m in _all) if ([_coming containsIndex:m.uid]) { back = YES, _chosen = _coming, _coming = nil; break; }
    NSIndexSet *at = [_letters indexesOfObjectsPassingTest:^BOOL(MLSummary *m, NSUInteger i, BOOL *stop) {
        for (MLSummary *one in [self _under:i]) if ([self->_chosen containsIndex:Key(one)]) return YES;
        return NO;
    }];
    _filling = YES;
    [messageTable reloadData];
    if ([at count]) [messageTable selectRowIndexes:at byExtendingSelection:NO];
    else [messageTable deselectAll:nil];
    _filling = NO;
    // What arrived meanwhile to a closed conversation was not chosen by anybody.
    NSMutableIndexSet *kept = [NSMutableIndexSet indexSet];
    [[self _uidsAt:at] enumerateIndexesUsingBlock:^(NSUInteger uid, BOOL *stop) { if ([self->_chosen containsIndex:uid]) [kept addIndex:uid]; }];
    _chosen = kept;
    [self _status];
    [self _showJunk];
    if (back) { [messageTable scrollRowToVisible:[at firstIndex]]; [self _read]; }
}

// MARK: - Conversations

- (BOOL)_grouped { return [[NSUserDefaults standardUserDefaults] boolForKey:Groups]; }

- (BOOL)_isOpen:(NSArray *)talk { for (MLSummary *m in talk) if ([_unfolded containsIndex:Key(m)]) return YES; return NO; }

- (NSString *)_sentOf:(MLServer *)server {
    for (MLMailbox *box in [server.store mailboxes]) if (box.canOpen && [box.use isEqualToString:@"sent"]) return box.path;
    return nil;
}
- (BOOL)_hasAnswers { return [self _grouped] && _path && ![@[ @"sent", @"drafts", @"junk", @"trash" ] containsObject:[self _useOf:_path] ?: @""]; }

// Those of the mailbox, with what the person answered. The first one is always of the mailbox, and the others go from the newest.
- (NSArray *)_talks {
    NSString *sent = [_all count] && ![[self _wanted] length] && [self _hasAnswers] ? [self _sentOf:_server] : nil;
    if (!sent) return MLConversations(_all);
    // That of all the mail has them already.
    NSMutableSet *here = [NSMutableSet set];
    for (MLSummary *m in _all) if ([m.identifier length]) [here addObject:m.identifier];
    NSMutableArray *both = [_all mutableCopy];
    for (MLSummary *m in [_server.store summariesIn:[_server.store mailboxAtPath:sent] matching:@""]) {
        if ([m.identifier length] && [here containsObject:m.identifier]) continue;
        MLAnswer *a = [MLAnswer new];
        a.uid = m.uid, a.from = m.from, a.to = m.to, a.subject = m.subject, a.identifier = m.identifier, a.references = m.references;
        a.date = m.date, a.size = m.size, a.hasParts = m.hasParts, a.isRead = YES;
        [both addObject:a];
    }
    NSMutableArray *talks = [NSMutableArray array];
    for (NSArray *__strong talk in MLConversations(both)) {
        if ([talk[0] isKindOfClass:[MLAnswer class]]) break;
        if ([[talk lastObject] isKindOfClass:[MLAnswer class]]) {
            NSArray *rest = [[talk subarrayWithRange:NSMakeRange(1, [talk count] - 1)] sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(MLSummary *a, MLSummary *b) {
                return a.date > b.date ? NSOrderedAscending : a.date < b.date ? NSOrderedDescending : NSOrderedSame;
            }];
            talk = [@[ talk[0] ] arrayByAddingObjectsFromArray:rest];
        }
        [talks addObject:talk];
    }
    return talks;
}

- (void)_arrangeLines {
    _letters = _all, _talks = nil, _inside = nil;
    if (![self _grouped]) return;
    NSMutableArray *lines = [NSMutableArray array], *talks = [NSMutableArray array];
    NSMutableIndexSet *inside = [NSMutableIndexSet indexSet];
    for (NSArray *talk in [self _talks]) {
        [lines addObject:talk[0]], [talks addObject:[talk count] > 1 ? talk : [NSNull null]];
        if ([talk count] < 2 || ![self _isOpen:talk]) continue;
        for (NSUInteger i = 1; i < [talk count]; i++) [inside addIndex:[lines count]], [lines addObject:talk[i]], [talks addObject:[NSNull null]];
    }
    _letters = lines, _talks = talks, _inside = inside;
}

// The conversation that begins at that line, or nil.
- (NSArray *)_talkAt:(NSUInteger)i { id talk = i < [_talks count] ? _talks[i] : nil; return talk == [NSNull null] ? nil : talk; }
// The messages that the line stands for: all of them if it is a closed conversation.
- (NSArray *)_under:(NSUInteger)i {
    NSArray *talk = [self _talkAt:i];
    return talk && ![self _isOpen:talk] ? talk : @[ _letters[i] ];
}

- (void)_askAnswers {
    if (!_path || ![self _grouped] || ![_server.password length]) return;
    MLMailbox *box = [_server.store mailboxAtPath:_path];
    if (box && [[_server.store uidsWithoutReferencesIn:box] count]) [_server readReferencesOf:_path];
    if ([self _hasAnswers] && ![_asked containsObject:_server.account.name]) { [_asked addObject:_server.account.name]; [self sentBy:_server]; }
}

- (void)sentBy:(MLServer *)server {
    NSString *sent = [self _grouped] && [server.password length] ? [self _sentOf:server] : nil;
    if (!sent) return;
    [server readMailbox:sent];
    if ([[server.store uidsWithoutReferencesIn:[server.store mailboxAtPath:sent]] count]) [server readReferencesOf:sent];
}

- (void)toggleConversations:(id)sender {
    [[NSUserDefaults standardUserDefaults] setBool:![self _grouped] forKey:Groups];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [_unfolded removeAllIndexes];
    // Only the one that is read: the others of its conversation were not seen.
    _chosen = _uid ? [NSIndexSet indexSetWithIndex:_uid] : nil, _coming = nil;
    [self _list];
    [self _chooseWhole];
    [self _askAnswers];
}

// The lines that are chosen count for all that they stand for.
- (void)_chooseWhole {
    _chosen = [self _uidsAt:[messageTable selectedRowIndexes]];
    [self _status];
    if ([messageTable selectedRow] >= 0) [messageTable scrollRowToVisible:[messageTable selectedRow]];
    [self _read];
}

- (BOOL)table:(NSTableView *)table turnsRow:(NSInteger)row open:(BOOL)open at:(NSPoint)p {
    if (table != messageTable) return NO;
    // From one of inside, the conversation is closed too.
    if (p.x < 0 && !open) while ([_inside containsIndex:row]) row--;
    NSArray *talk = [self _talkAt:row];
    if (!talk) return NO;
    BOOL was = [self _isOpen:talk];
    if (p.x >= 0) {
        NSRect r = [table frameOfCellAtColumn:[table columnWithIdentifier:@"from"] row:row];
        if (p.x < NSMinX(r) || p.x > NSMinX(r) + MLFoldWidth + 3) return NO;
        open = !was;
    }
    if (open == was) return NO;
    NSMutableIndexSet *uids = [NSMutableIndexSet indexSet], *chosen = [NSMutableIndexSet indexSet];
    for (MLSummary *m in talk) [uids addIndex:Key(m)];
    if (_chosen) [chosen addIndexes:_chosen];
    BOOL touched = NO;
    for (MLSummary *m in talk) touched = touched || [chosen containsIndex:Key(m)];
    if (open) {
        [_unfolded addIndexes:uids];
        // Of all of them, the one that is read stays.
        if (touched) [chosen removeIndexes:uids], [chosen addIndex:[uids containsIndex:_uid] ? _uid : Key(talk[0])];
    } else [_unfolded removeIndexes:uids];
    _chosen = chosen, _coming = nil;
    [self _list];
    [self _chooseWhole];
    return YES;
}

- (void)_status {
    if ([_pointed length]) { [statusText setStringValue:_pointed]; return; }
    for (MLServer *s in _servers) if (_doing[s.account.name]) { [statusText setStringValue:_doing[s.account.name]]; return; }
    for (MLServer *s in _servers) if (_failed[s.account.name]) { [statusText setStringValue:_failed[s.account.name]]; return; }
    for (MLServer *s in _servers) if (_missing[s.account.name]) { [statusText setStringValue:[NSString stringWithFormat:@"A rule moves messages to %@, that is not there.", _missing[s.account.name]]]; return; }
    if ([[self _here] count] > 1) { [statusText setStringValue:[NSString stringWithFormat:@"%lu of %lu messages chosen", (unsigned long)[[self _here] count], (unsigned long)[_all count]]]; return; }
    [statusText setStringValue:_path ? [NSString stringWithFormat:[_all count] == 1 ? @"%lu message" : @"%lu messages", (unsigned long)[_all count]] : @""];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return [table == boxTable ? _rows : _letters count]; }

- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)i {
    NSString *what = [column identifier];
    if (table == boxTable) {
        MLRow *row = _rows[i];
        if ([what isEqualToString:@"mailboxes"]) return row.title;
        return row.box.unread && ![@[ @"all", @"trash", @"junk", @"sent" ] containsObject:row.box.use ?: @""] ? [NSString stringWithFormat:@"%lu", (unsigned long)row.box.unread] : @"";
    }
    MLSummary *m = _letters[i];
    if ([what isEqualToString:@"mark"]) {
        BOOL new = NO, flagged = NO, parts = NO;
        for (MLSummary *one in [self _under:i]) new = new || !one.isRead, flagged = flagged || one.isFlagged, parts = parts || one.hasParts;
        return [NSString stringWithFormat:@"%@%@%@%@", new ? @"•" : @"", flagged ? @"!" : @"", m.isAnswered ? @"«" : @"", parts ? @"+" : @""];
    }
    if ([what isEqualToString:@"from"]) {
        MLMailbox *box = nil;
        for (MLRow *row in _rows) if (row.server == _server && [row.box.path isEqualToString:_path]) box = row.box;
        BOOL mine = [box.use isEqualToString:@"sent"] || [box.use isEqualToString:@"drafts"];
        return mine || Key(m) > Sent ? [@"To " stringByAppendingString:m.to] : m.from;
    }
    if ([what isEqualToString:@"subject"]) return [m.subject length] ? m.subject : @"(no subject)";
    return m.date ? [self _when:m.date] : @"";
}

// Of today the hour; of this year the day; of the others all of it.
- (NSString *)_when:(NSTimeInterval)when {
    time_t t = when, now = time(NULL);
    struct tm a, b;
    char text[40];
    localtime_r(&t, &a), localtime_r(&now, &b);
    strftime(text, sizeof text, a.tm_year != b.tm_year ? "%b %e, %Y" : a.tm_yday == b.tm_yday ? "%H:%M" : "%b %e, %H:%M", &a);
    return @(text);
}

- (void)tableView:(NSTableView *)table willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)i {
    BOOL strong = NO;
    if (table == boxTable) strong = !((MLRow *)_rows[i]).box || ((MLRow *)_rows[i]).box.unread;
    else for (MLSummary *m in [self _under:i]) strong = strong || !m.isRead;
    if ([cell isKindOfClass:[MLNameCell class]]) {
        NSArray *talk = [self _talkAt:i];
        MLNameCell *name = cell;
        name.fold = !talk ? MLFoldNone : [self _isOpen:talk] ? MLFoldOpen : MLFoldClosed;
        name.count = [talk count];
        name.indent = !_talks ? 0 : [_inside containsIndex:i] ? 2 * MLFoldWidth : MLFoldWidth;
    }
    [cell setFont:strong ? [NSFont boldSystemFontOfSize:12] : [NSFont systemFontOfSize:12]];
    if ([cell respondsToSelector:@selector(setLineBreakMode:)]) [cell setLineBreakMode:NSLineBreakByTruncatingTail];
}

- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)i { return table != boxTable || ((MLRow *)_rows[i]).box.canOpen; }

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (_filling) return;
    NSTableView *table = [notification object];
    NSInteger i = [table selectedRow];
    if (table == boxTable) {
        if (i >= 0 && !(((MLRow *)_rows[i]).server == _server && [((MLRow *)_rows[i]).box.path isEqualToString:_path])) [self _open:_rows[i]];
        return;
    }
    _chosen = [self _uidsAt:[messageTable selectedRowIndexes]], _coming = nil;
    [self _read];
}

- (NSIndexSet *)_uidsAt:(NSIndexSet *)rows {
    NSMutableIndexSet *uids = [NSMutableIndexSet indexSet];
    [rows enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { if (i < [self->_letters count]) for (MLSummary *m in [self _under:i]) [uids addIndex:Key(m)]; }];
    return uids;
}

// Those that are chosen of the mailbox that is open, without the answers of the person: what something can be done to.
- (NSIndexSet *)_here {
    NSMutableIndexSet *uids = _chosen ? [_chosen mutableCopy] : [NSMutableIndexSet indexSet];
    [uids removeIndexesInRange:NSMakeRange(Sent, Sent)];
    return uids;
}
// Of the list, those that are chosen.
- (NSArray *)_these { return [_all objectsAtIndexes:[_all indexesOfObjectsPassingTest:^BOOL(MLSummary *m, NSUInteger i, BOOL *stop) { return [self->_chosen containsIndex:m.uid]; }]]; }

// With many lines chosen, none is read; of a closed conversation, the newest.
- (void)_read {
    MLSummary *m = nil;
    NSIndexSet *at = [messageTable selectedRowIndexes];
    if ([at count] == 1 && [at firstIndex] < [_letters count])
        for (MLSummary *one in [self _under:[at firstIndex]]) if ([_chosen containsIndex:Key(one)]) { m = one; break; }
    if (m && Key(m) == _uid && _message) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_seen) object:nil];
    if (!m) { _uid = 0; [self _showMessage:nil]; return; }
    NSUInteger uid = _uid = Key(m);
    NSString *path = _path, *from = uid < Sent ? path : [self _sentOf:_server];
    MLServer *server = _server;
    [self _showMessage:nil];
    [subjectText setStringValue:m.subject ?: @""], [fromText setStringValue:m.from ?: @""];
    if (!from) return;
    [server readMessage:m.uid of:from then:^(NSData *raw) {
        // Meanwhile the person may have chosen another.
        if (self->_uid != uid || self->_server != server || ![self->_path isEqualToString:path] || !raw) return;
        [self _showMessage:[[MLMessage alloc] initWithData:raw]];
        // One that is only passed over is still new.
        [self performSelector:@selector(_seen) withObject:nil afterDelay:1];
    }];
}

- (void)_seen { if (_uid && _uid < Sent && _message) [self _mark:MLMarkRead as:YES these:[NSIndexSet indexSetWithIndex:_uid]]; }

// MARK: - To order them

- (void)_mark:(MLMark)mark as:(BOOL)on these:(NSIndexSet *)uids {
    if (![uids count] || !_path) return;
    [_server mark:mark as:on messages:uids of:_path];
    [self _fill], [self _list];
}

- (void)markRead:(id)sender { if ([[self _here] count]) [self _mark:MLMarkRead as:YES these:[self _here]]; else NSBeep(); }
- (void)markUnread:(id)sender {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_seen) object:nil];
    if ([[self _here] count]) [self _mark:MLMarkRead as:NO these:[self _here]]; else NSBeep();
}
- (BOOL)_allFlagged { for (MLSummary *m in [self _these]) if (!m.isFlagged) return NO; return [[self _here] count] > 0; }
- (void)toggleFlag:(id)sender { if ([[self _here] count]) [self _mark:MLMarkFlagged as:![self _allFlagged] these:[self _here]]; else NSBeep(); }

// They go, and the one that was below them is read; or the one above, if they were the last.
- (void)_take:(NSIndexSet *)uids with:(void (^)(void))work {
    _coming = nil;
    NSIndexSet *next = nil, *after = nil;
    BOOL passed = NO;
    for (NSUInteger i = 0; i < [_letters count]; i++) {
        NSMutableIndexSet *stay = [[self _uidsAt:[NSIndexSet indexSetWithIndex:i]] mutableCopy];
        [stay removeIndexesInRange:NSMakeRange(Sent, Sent)];
        NSUInteger had = [stay count];
        [stay removeIndexes:uids];
        if ([stay count] < had) passed = YES, after = nil;
        if (![stay count]) continue;
        if (!passed) next = stay; else if (!after) after = stay;
    }
    if (after) next = after;
    work();
    _chosen = next;
    [self _fill], [self _list];
    if ([messageTable selectedRow] >= 0) [messageTable scrollRowToVisible:[messageTable selectedRow]];
    [self _read];
}

- (NSString *)_count:(NSUInteger)n { return n == 1 ? @"the message" : [NSString stringWithFormat:@"the %lu messages", (unsigned long)n]; }

- (NSString *)_trashOf:(MLServer *)server {
    NSString *trash = nil;
    for (MLMailbox *box in [server.store mailboxes]) if (box.canOpen && [box.use isEqualToString:@"trash"]) trash = box.path;
    return trash;
}

- (NSString *)_useOf:(NSString *)path { return path ? [_server.store mailboxAtPath:path].use : nil; }

// The servers learn from it: Gmail and iCloud put there the next ones like them. From there, it takes them back to the inbox.
- (void)toggleJunk:(id)sender {
    NSIndexSet *uids = [self _here];
    NSString *use = [self _useOf:_path], *to = nil;
    BOOL back = [use isEqualToString:@"junk"];
    if (![uids count] || [use isEqualToString:@"sent"] || [use isEqualToString:@"drafts"]) { NSBeep(); return; }
    for (MLMailbox *box in [_server.store mailboxes]) if (box.canOpen && [box.use isEqualToString:back ? @"inbox" : @"junk"]) to = box.path;
    if (!to) { [self _sorry:[NSString stringWithFormat:@"%@ has no mailbox for the junk.", _server.account.name]]; return; }
    [self _move:uids to:to called:back ? @"Not Junk" : @"Junk"];
}

- (void)_showJunk {
    BOOL back = [[self _useOf:_path] isEqualToString:@"junk"];
    NSString *title = back ? @"Not Junk" : @"Junk";
    if ([[junkButton title] isEqualToString:title]) return;
    [junkButton setTitle:title];
    [junkButton setImage:[NSImage imageNamed:back ? @"NotJunk" : @"Junk"]];
    [junkButton setToolTip:back ? @"Take it back to the Inbox" : @"Put it in the Junk"];
}

- (void)emptyTrash:(id)sender {
    MLServer *server = _server;
    NSString *trash = [self _trashOf:server];
    if (!trash) { NSBeep(); return; }
    [server lookAtAllOf:trash then:^(NSIndexSet *uids, unsigned validity) {
        if (!uids) [self performSelector:@selector(_sorry:) withObject:@"The Trash could not be read, and nothing was deleted." afterDelay:0];
        else if (![uids count]) [self performSelector:@selector(_sorry:) withObject:[NSString stringWithFormat:@"The Trash of %@ is empty.", server.account.name] afterDelay:0];
        else [self performSelector:@selector(_empty:) withObject:@[ server, trash, uids, @(validity) ] afterDelay:0];
    }];
}

- (void)_empty:(NSArray *)what {
    MLServer *server = what[0];
    NSString *trash = what[1];
    NSIndexSet *uids = what[2];
    if (NSRunAlertPanel(@"Empty Trash", @"Delete for ever %@ in the Trash of %@? This cannot be undone.", @"Cancel", @"Empty", nil, [self _count:[uids count]], server.account.name) != NSAlertAlternateReturn) return;
    // The account may have been removed meanwhile.
    if (![_servers containsObject:server]) return;
    [server eraseAll:uids of:trash validity:[what[3] unsignedIntValue]];
    [self _fill];
    if (server == _server && [trash isEqualToString:_path]) { [self _list]; if (![_chosen count]) [self _read]; }
}

- (void)deleteMessages:(id)sender {
    NSIndexSet *uids = [self _here];
    if (![uids count] || !_path) { NSBeep(); return; }
    MLServer *server = _server;
    NSString *path = _path, *trash = [self _trashOf:server];
    if (trash && ![trash isEqualToString:path]) { [self _move:uids to:trash called:@"Delete"]; return; }
    // From there they do not come back.
    if (NSRunAlertPanel(@"Delete", @"%@Delete %@ for ever?", @"Cancel", @"Delete", nil, trash ? @"" : @"This account has no Trash. ", [self _count:[uids count]]) != NSAlertAlternateReturn) return;
    // Meanwhile it may have been taken by another.
    if (server != _server || ![path isEqualToString:_path]) return;
    [self _take:uids with:^{ [server eraseMessages:uids of:path]; }];
}

- (void)moveMessages:(id)sender {
    NSIndexSet *uids = [self _here];
    if (![uids count] || !_path) { NSBeep(); return; }
    MLServer *server = _server;
    NSString *path = _path;
    NSMutableArray *places = [NSMutableArray array];
    for (MLMailbox *box in [server.store mailboxes]) if (MLMailboxTakes(box, path)) [places addObject:box];
    NSString *to = [MLMovePanel chooseFrom:places saying:[NSString stringWithFormat:@"Move %@ to:", [self _count:[uids count]]]];
    if (to && server == _server && [path isEqualToString:_path]) [self _move:uids to:to called:@"Move"];
}

// Of the mailbox that is seen, and it can be undone.
- (void)_move:(NSIndexSet *)uids to:(NSString *)other called:(NSString *)name {
    MLServer *server = _server;
    NSString *path = _path;
    [self _take:uids with:^{
        MLMove *move = [server moveMessages:uids of:path to:other];
        if (move) [self _canUndo:move in:server called:name];
    }];
}

- (void)_canUndo:(MLMove *)move in:(MLServer *)server called:(NSString *)name {
    [_moves registerUndoWithTarget:self selector:@selector(_undo:) object:@[ server, move, name ]];
    [_moves setActionName:name];
}

// Undoing is another move, and that one can be undone too: it is the redo.
- (void)_undo:(NSArray *)what {
    MLServer *server = what[0];
    [self _canUndo:[server undoMove:what[1]] in:server called:what[2]];
}

- (NSUndoManager *)windowWillReturnUndoManager:(NSWindow *)w {
    NSResponder *who = [w firstResponder];
    return [who isKindOfClass:[NSText class]] && [(NSText *)who isFieldEditor] ? _words : _moves;
}

- (BOOL)tableView:(NSTableView *)table writeRowsWithIndexes:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)board {
    if (table != messageTable || !_path) return NO;
    NSMutableArray *uids = [NSMutableArray array];
    [[self _uidsAt:rows] enumerateIndexesUsingBlock:^(NSUInteger uid, BOOL *stop) { if (uid < Sent) [uids addObject:[NSString stringWithFormat:@"%lu", (unsigned long)uid]]; }];
    if (![uids count]) return NO;
    [board declareTypes:@[ Letters ] owner:nil];
    return [board setPropertyList:@{ @"Account" : _server.account.name, @"Path" : _path, @"Messages" : uids } forType:Letters];
}

// Only inside the same account.
- (NSDragOperation)tableView:(NSTableView *)table validateDrop:(id<NSDraggingInfo>)drag proposedRow:(NSInteger)i proposedDropOperation:(NSTableViewDropOperation)operation {
    if (table != boxTable || [drag draggingSource] != messageTable || i < 0 || i >= (NSInteger)[_rows count]) return NSDragOperationNone;
    MLRow *row = _rows[i];
    if (operation != NSTableViewDropOn) [table setDropRow:i dropOperation:NSTableViewDropOn];
    return row.server == _server && row.box && MLMailboxTakes(row.box, _path) ? NSDragOperationMove : NSDragOperationNone;
}

- (BOOL)tableView:(NSTableView *)table acceptDrop:(id<NSDraggingInfo>)drag row:(NSInteger)i dropOperation:(NSTableViewDropOperation)operation {
    NSDictionary *what = [[drag draggingPasteboard] propertyListForType:Letters];
    if (i < 0 || i >= (NSInteger)[_rows count]) return NO;
    MLRow *row = _rows[i];
    MLServer *server = _server;
    NSString *path = _path, *to = row.box.path;
    if (row.server != server || !row.box || !MLMailboxTakes(row.box, path) || ![what[@"Path"] isEqualToString:path] || ![what[@"Account"] isEqualToString:server.account.name]) return NO;
    NSMutableIndexSet *uids = [NSMutableIndexSet indexSet];
    for (NSString *uid in what[@"Messages"]) [uids addIndex:[uid longLongValue]];
    [self _move:uids to:to called:@"Move"];
    return YES;
}

// MARK: - The rules

// The first one that fits is the one that counts. moved: what to do with each move. It says how many it touched.
- (NSUInteger)_rule:(NSDictionary *)letters of:(MLServer *)server in:(NSString *)path moved:(void (^)(MLMove *))moved {
    NSArray *rules = server.account.rules;
    NSMutableArray *groups = [NSMutableArray array];
    for (NSUInteger i = 0; i < [rules count]; i++) [groups addObject:[NSMutableIndexSet indexSet]];
    for (NSNumber *uid in letters) for (NSUInteger i = 0; i < [rules count]; i++) if ([rules[i] fits:letters[uid]]) { [groups[i] addIndex:[uid unsignedLongValue]]; break; }
    NSUInteger all = 0;
    [_missing removeObjectForKey:server.account.name];
    for (NSUInteger i = 0; i < [rules count]; i++) {
        MLRule *rule = rules[i];
        NSIndexSet *uids = groups[i];
        if (![uids count]) continue;
        all += [uids count];
        if (rule.marksRead) [server mark:MLMarkRead as:YES messages:uids of:path];
        if (rule.flags) [server mark:MLMarkFlagged as:YES messages:uids of:path];
        if (![rule.to length] || [rule.to isEqualToString:path]) continue;
        MLMove *move = [server moveMessages:uids of:path to:rule.to];
        if (!move) { _missing[server.account.name] = MLMailboxName(rule.to); continue; }
        if (moved) moved(move);
        // Its number of new ones is the only thing that tells that something arrived there.
        [server readMailbox:rule.to];
    }
    return all;
}

- (void)server:(MLServer *)server arrived:(NSDictionary *)letters in:(NSString *)path {
    if (![self _rule:letters of:server in:path moved:nil]) return;
    [self _fill];
    if (server == _server && [path isEqualToString:_path]) { [self _list]; if (![_chosen count] && _uid) [self _read]; }
}

- (void)server:(MLServer *)server received:(NSUInteger)count { [_owner windowReceives]; }

- (void)applyRules:(id)sender {
    NSIndexSet *uids = [self _here];
    if (![uids count] || !_path) { NSBeep(); return; }
    MLServer *server = _server;
    NSString *path = _path;
    [server readLetters:uids of:path then:^(NSDictionary *letters) {
        if (!letters || server != self->_server || ![path isEqualToString:self->_path]) return;
        NSMutableIndexSet *go = [NSMutableIndexSet indexSet];
        for (NSNumber *uid in letters) for (MLRule *rule in server.account.rules) if ([rule fits:letters[uid]]) {
            if ([rule.to length] && ![rule.to isEqualToString:path] && [server.store mailboxAtPath:rule.to].canOpen) [go addIndex:[uid unsignedLongValue]];
            break;
        }
        __block NSUInteger some = 0;
        // All that they moved comes back at once.
        void (^work)(void) = ^{ some = [self _rule:letters of:server in:path moved:^(MLMove *move) { [self _canUndo:move in:server called:@"Rules"]; }]; };
        if ([go count]) [self _take:go with:work]; else { work(); [self _fill], [self _list]; }
        if (!some) [self performSelector:@selector(_sorry:) withObject:@"No rule is for these messages." afterDelay:0];
    }];
}

- (void)rulesChanged { [_missing removeAllObjects]; [self _status]; }
- (NSString *)address { return [[_message people:@"from"] firstObject][@"address"]; }

// MARK: - The message

// The real address is always seen: the name is chosen by whoever writes.
static NSString *People(MLMessage *m, NSString *header) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *who in [m people:header])
        [all addObject:![who[@"address"] length] ? who[@"name"] ?: @"" : [who[@"name"] length] ? [NSString stringWithFormat:@"%@ <%@>", who[@"name"], who[@"address"]] : who[@"address"]];
    return [all componentsJoinedByString:@", "];
}

- (void)_showMessage:(MLMessage *)m {
    if (m != _message) _pictures = NO;
    _pointed = nil;
    _message = m;
    NSString *to = m ? People(m, @"to") : @"", *cc = m ? People(m, @"cc") : @"";
    [fromText setStringValue:m ? People(m, @"from") : @""];
    [subjectText setStringValue:m.subject ?: @""];
    [toText setStringValue:[cc length] ? [NSString stringWithFormat:@"%@; copy to %@", to, cc] : to];
    NSTimeInterval when = m ? MLDateOfHeader([m header:@"date"]) : 0;
    char text[60] = "";
    if (when) { time_t t = when; struct tm a; localtime_r(&t, &a); strftime(text, sizeof text, "%A, %B %e, %Y, %H:%M", &a); }
    [dateText setStringValue:@(text)];
    [partPopUp removeAllItems];
    for (MLPart *p in m.parts) {
        // Two with the same name are two.
        [[partPopUp menu] addItemWithTitle:[NSString stringWithFormat:@"%@ (%@)", p.name, [self _size:[p.data length]]] action:NULL keyEquivalent:@""];
    }
    [[partPopUp cell] setAltersStateOfSelectedItem:NO];
    BOOL some = [m.parts count] > 0;
    [partPopUp setHidden:!some], [saveButton setHidden:!some];
    if (some) [partPopUp selectItemAtIndex:0], [partPopUp synchronizeTitleAndSelectedItem];
    [self _arrange];
    NSString *body = m.text ?: @"";
    if (m && _source) body = MLStringFromBytes(m.data, nil);
    else if (m && _headers) {
        NSString *raw = MLStringFromBytes(m.data, nil);
        NSRange end = [raw rangeOfString:@"\r\n\r\n"];
        body = [NSString stringWithFormat:@"%@\n\n%@", end.length ? [raw substringToIndex:end.location] : @"", body];
    }
    [textView setString:[body stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]];
    [textView setFont:_source ? [NSFont userFixedPitchFontOfSize:12] : [NSFont userFontOfSize:12]];
    [textView scrollRangeToVisible:NSMakeRange(0, 0)];
    BOOL web = _page && [m.html length] && !_plain && !_source && !_headers;
    BOOL pictures = _pictures || (web && ![self _isJunk] && [MLPictures areShownIn:m]);
    [picturesPopUp setHidden:!web || pictures || !MLPageHasOutside(m.html)];
    if (![picturesPopUp isHidden]) [self _fillPictures];
    if (web) [_page showMessage:m pictures:pictures];
    [_page setHidden:!web];
    [self _status];
}

- (NSString *)_size:(NSUInteger)n {
    return n < 1024 ? [NSString stringWithFormat:@"%lu bytes", (unsigned long)n] : n < 1048576 ? [NSString stringWithFormat:@"%.0f KB", n / 1024.] : [NSString stringWithFormat:@"%.1f MB", n / 1048576.];
}

- (void)savePart:(id)sender {
    NSInteger i = [partPopUp indexOfSelectedItem];
    if (i < 0 || i >= (NSInteger)[_message.parts count]) return;
    MLPart *part = _message.parts[i];
    NSSavePanel *panel = [NSSavePanel savePanel];
    [panel setTitle:@"Save Attachment"];
    if ([panel runModalForDirectory:nil file:part.name] != NSOKButton) return;
    NSString *file = [panel filename];
    BOOL directory = NO;
    // Only a directory was written: it goes inside with its name, if there is not one already.
    if ([[NSFileManager defaultManager] fileExistsAtPath:file isDirectory:&directory] && directory) {
        file = [file stringByAppendingPathComponent:part.name];
        if ([[NSFileManager defaultManager] fileExistsAtPath:file] && NSRunAlertPanel(@"Save Attachment", @"%@ is already there.", @"Cancel", @"Replace", nil,
            part.name) != NSAlertAlternateReturn) return;
    }
    NSError *error = nil;
    if (![part.data writeToFile:file options:NSAtomicWrite error:&error])
        NSRunAlertPanel(@"Save Attachment", @"%@ could not be saved. %@", @"OK", nil, nil, part.name, [error localizedDescription] ?: @"");
}

- (void)toggleHeaders:(id)sender { _headers = !_headers, _source = NO; [self _showMessage:_message]; }
- (void)toggleSource:(id)sender { _source = !_source, _headers = NO; [self _showMessage:_message]; }
- (void)togglePlain:(id)sender { _plain = !_plain, _source = _headers = NO; [self _showMessage:_message]; }
- (void)showPictures:(id)sender { _pictures = YES; [self _showMessage:_message]; }

// What the button offers for the message that is read. The first one is its title.
- (void)_fillPictures {
    NSString *domain = [MLPictures domainOf:_message];
    NSMenu *menu = [picturesPopUp menu];
    [picturesPopUp removeAllItems];
    [picturesPopUp setAutoenablesItems:NO];
    [menu addItemWithTitle:@"Show Pictures" action:NULL keyEquivalent:@""];
    [menu addItemWithTitle:@"This Time" action:@selector(showPictures:) keyEquivalent:@""];
    // Not when it is allowed already, and is not shown because of something else.
    if (domain && ![MLPictures areOfAll] && ![MLPictures domainFor:domain]) [menu addItemWithTitle:[@"Always from " stringByAppendingString:domain] action:@selector(showDomainPictures:) keyEquivalent:@""];
    if (![MLPictures areOfAll]) [menu addItemWithTitle:@"Always from All Domains..." action:@selector(showAllPictures:) keyEquivalent:@""];
    for (NSMenuItem *item in [menu itemArray]) [item setTarget:self];
    [picturesPopUp synchronizeTitleAndSelectedItem];
}

- (void)showDomainPictures:(id)sender {
    NSString *domain = [MLPictures domainOf:_message];
    if (!domain) { NSBeep(); return; }
    if (![MLPictures domainFor:domain]) [MLPictures setDomains:[[MLPictures domains] arrayByAddingObject:domain]];
    [self showPictures:nil];
}

- (void)showAllPictures:(id)sender { [self performSelector:@selector(_askAllPictures) withObject:nil afterDelay:0]; }
- (void)_askAllPictures {
    if (NSRunAlertPanel(@"Show Pictures", @"Always show the pictures of all the messages? Whoever sends you one will know that you read it, and when.\n\n"
        @"Those of the junk, and those that your server says are false, are still not shown by themselves. It is changed in Accounts, Pictures.",
        @"Cancel", @"Always Show", nil) != NSAlertAlternateReturn) return;
    [MLPictures setOfAll:YES];
    [self showPictures:nil];
}

// There nobody is believed.
- (BOOL)_isJunk {
    for (MLMailbox *box in [_server.store mailboxes]) if ([box.path isEqualToString:_path]) return [box.use isEqualToString:@"junk"];
    return NO;
}

- (void)toggleDomainPictures:(id)sender {
    NSString *domain = [MLPictures domainOf:_message], *kept = [MLPictures domainFor:domain];
    if (!domain) { NSBeep(); return; }
    NSMutableArray *all = [[MLPictures domains] mutableCopy];
    if (kept) [all removeObject:kept]; else [all addObject:domain];
    [MLPictures setDomains:all];
    // The person is looking at this one, and has just said it.
    _pictures = !kept;
    [self _showMessage:_message];
}

- (void)picturesChanged { _pictures = NO; [self _showMessage:_message]; }

// MARK: - To write

- (void)writeMessage:(id)sender { [_owner windowWrites:[MLDraft new] from:_server]; }
// Only of who the person wants: anybody can write.
- (void)addSender:(id)sender {
    NSDictionary *who = [[_message people:@"from"] firstObject];
    if (!MLIsAddress(who[@"address"])) { NSBeep(); return; }
    [[MLAddressBook shared] add:who];
    [statusText setStringValue:[NSString stringWithFormat:@"%@ is in the addresses.", who[@"address"]]];
}

- (void)reply:(id)sender { if (_message) [_owner windowWrites:[MLDraft answerTo:_message all:NO mine:[_owner addresses]] from:_server]; else NSBeep(); }
- (void)replyToAll:(id)sender { if (_message) [_owner windowWrites:[MLDraft answerTo:_message all:YES mine:[_owner addresses]] from:_server]; else NSBeep(); }
- (void)forward:(id)sender { if (_message) [_owner windowWrites:[MLDraft forwardOf:_message] from:_server]; else NSBeep(); }

// MARK: - The page

- (void)page:(MLPage *)page points:(NSString *)address { _pointed = address; [self _status]; }

- (void)page:(MLPage *)page opens:(NSString *)address {
    NSString *kind = [[[NSURL URLWithString:address] scheme] lowercaseString];
    if ([kind isEqualToString:@"mailto"]) { [_owner windowWrites:[MLDraft draftForLink:address] from:_server]; return; }
    // The rest could open anything of this computer.
    if (![@[ @"http", @"https" ] containsObject:kind ?: @""]) { NSBeep(); return; }
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSURL *url = [NSURL URLWithString:address];
    NSString *host = [url host], *browser = [[workspace getBestAppInRole:nil forScheme:kind] stringByDeletingPathExtension];
    // The long ones carry letters that say nothing to a person.
    NSString *seen = [address length] > 200 ? [[address substringToIndex:200] stringByAppendingString:@"..."] : address;
    if (![host length]) { NSBeep(); return; }
    if (!browser) {
        NSRunAlertPanel(@"Open Link", @"There is no browser to open it. Install one, like WebBrowser, in an Applications directory.\n\n%@", @"OK", nil, nil, seen);
        return;
    }
    // What the message says of a link may be false: this is where it really goes.
    if (NSRunAlertPanel(@"Open Link", @"This link goes to:\n\n%@\n\nOpen it in %@ only if you trust it.%@\n\n%@", @"Cancel", @"Open", nil, host, browser,
        [kind isEqualToString:@"http"] ? @" The connection is not encrypted." : @"", seen) != NSAlertAlternateReturn) return;
    if (![workspace openURL:url]) NSRunAlertPanel(@"Open Link", @"%@ could not be opened.", @"OK", nil, nil, browser);
}

- (void)pageEnded:(MLPage *)page {
    [page setHidden:YES], [picturesPopUp setHidden:YES];
    _pointed = nil;
    [self _status];
}

- (void)_move:(int)by {
    NSInteger i = [messageTable selectedRow] + by;
    if ([messageTable selectedRow] < 0) i = 0;
    if (i < 0 || i >= (NSInteger)[_letters count]) { NSBeep(); return; }
    [messageTable selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
    [messageTable scrollRowToVisible:i];
}
- (void)previousMessage:(id)sender { [self _move:-1]; }
- (void)nextMessage:(id)sender { [self _move:1]; }

- (NSString *)_wanted { return [[searchField stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; }
- (void)_forget {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_lookInside) object:nil];
    _sought = nil, _found = nil;
}

// The names and the subjects are here; what the messages say, in the server.
- (void)search:(id)sender {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_lookInside) object:nil];
    [self _list];
    [self _lookInside];
}
- (void)_lookInside {
    NSString *words = [self _wanted], *path = _path;
    MLServer *server = _server;
    if (![words length] || [words isEqualToString:_sought] || !path || ![server.password length]) return;
    _sought = words, _found = nil;
    [server search:words in:path then:^(NSIndexSet *uids) {
        // The person may be at something else already.
        if (server != self->_server || ![path isEqualToString:self->_path] || ![words isEqualToString:self->_sought]) return;
        // If it could not be, it can be asked for again.
        if (!uids) { self->_sought = nil; return; }
        self->_found = uids;
        [self _list];
    }];
}
- (void)controlTextDidChange:(NSNotification *)notification {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_list) object:nil];
    [self performSelector:@selector(_list) withObject:nil afterDelay:.25];
    if ([[self _wanted] isEqualToString:_sought]) return;
    [self _forget];
    // When it stops writing. Of one or two letters there would be too many; with Return they are looked for too.
    if ([[self _wanted] length] > 2) [self performSelector:@selector(_lookInside) withObject:nil afterDelay:1];
}
- (void)findMail:(id)sender { [self show]; [window makeFirstResponder:searchField]; }

- (void)checkMail:(id)sender {
    if (![_owner windowUnlocks]) return;
    for (MLServer *s in _servers) {
        [s readMailboxes];
        [s readMailbox:@"INBOX"];
    }
    if (_path && ![_path isEqualToString:@"INBOX"]) [_server readMailbox:_path];
    [_asked removeAllObjects];
    [self _askAnswers];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a = [item action];
    if (sel_isEqual(a, @selector(toggleConversations:))) { [item setState:[self _grouped]]; return YES; }
    if (sel_isEqual(a, @selector(toggleHeaders:))) [item setState:_headers];
    if (sel_isEqual(a, @selector(toggleSource:))) [item setState:_source];
    if (sel_isEqual(a, @selector(togglePlain:))) { [item setState:_plain]; return _page && [_message.html length]; }
    if (sel_isEqual(a, @selector(showPictures:))) return ![picturesPopUp isHidden];
    if (sel_isEqual(a, @selector(toggleDomainPictures:))) {
        NSString *domain = [MLPictures domainOf:_message], *kept = [MLPictures domainFor:domain];
        NSString *title = kept ? [@"Stop Showing Pictures from " stringByAppendingString:kept] : [@"Always Show Pictures from " stringByAppendingString:domain ?: @"Domain"];
        if (![[item title] isEqualToString:title]) [item setTitle:title];
        return domain && _page && ![MLPictures areOfAll];
    }
    if (sel_isEqual(a, @selector(addSender:))) return MLIsAddress(self.address) && ![[MLAddressBook shared] has:self.address];
    if (sel_isEqual(a, @selector(reply:)) || sel_isEqual(a, @selector(replyToAll:)) || sel_isEqual(a, @selector(forward:))) return _message != nil;
    if (sel_isEqual(a, @selector(deleteMessages:)) || sel_isEqual(a, @selector(moveMessages:)) || sel_isEqual(a, @selector(toggleFlag:))) return [[self _here] count] > 0;
    if (sel_isEqual(a, @selector(toggleJunk:))) {
        NSString *use = [self _useOf:_path], *title = [use isEqualToString:@"junk"] ? @"Not Junk" : @"Junk";
        if (![[item title] isEqualToString:title]) [item setTitle:title];
        return [[self _here] count] > 0 && ![use isEqualToString:@"sent"] && ![use isEqualToString:@"drafts"];
    }
    if (sel_isEqual(a, @selector(emptyTrash:))) return [self _trashOf:_server] != nil;
    if (sel_isEqual(a, @selector(applyRules:))) return [[self _here] count] > 0 && [_server.account.rules count];
    if (sel_isEqual(a, @selector(markRead:)) || sel_isEqual(a, @selector(markUnread:))) {
        for (MLSummary *m in [self _these]) if (m.isRead != sel_isEqual(a, @selector(markRead:))) return YES;
        return NO;
    }
    if (sel_isEqual(a, @selector(savePart:))) return [_message.parts count] > 0;
    if (sel_isEqual(a, @selector(toggleHeaders:)) || sel_isEqual(a, @selector(toggleSource:))) return _message != nil;
    if (sel_isEqual(a, @selector(nextMessage:)) || sel_isEqual(a, @selector(previousMessage:))) return [_letters count] > 0;
    if (sel_isEqual(a, @selector(checkMail:))) return [_servers count] > 0;
    return YES;
}

// The list of mailboxes keeps its width.
- (void)splitView:(NSSplitView *)split resizeSubviewsWithOldSize:(NSSize)old {
    NSView *a = [split subviews][0], *b = [split subviews][1];
    NSSize all = [split bounds].size;
    CGFloat bar = [split dividerThickness];
    if (split == splitView) {
        CGFloat x = MIN([a frame].size.width, all.width - 200);
        [a setFrame:NSMakeRect(0, 0, x, all.height)], [b setFrame:NSMakeRect(x + bar, 0, all.width - x - bar, all.height)];
    } else {
        CGFloat y = MAX(60, MIN([a frame].size.height, all.height - 160));
        [a setFrame:NSMakeRect(0, 0, all.width, y)], [b setFrame:NSMakeRect(0, y + bar, all.width, all.height - y - bar)];
    }
}
- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)min ofSubviewAt:(NSInteger)i { return split == splitView ? 100 : 60; }
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)max ofSubviewAt:(NSInteger)i { return split == splitView ? [split bounds].size.width - 200 : [split bounds].size.height - 160; }

// MARK: - News of the servers

- (void)serverChangedMailboxes:(MLServer *)server { [self _fill]; [_owner windowKnowsMailboxesOf:server]; }
- (void)server:(MLServer *)server changedMailbox:(NSString *)path {
    [self _fill];
    if (server == _server && ([path isEqualToString:_path] || ([self _hasAnswers] && [path isEqualToString:[self _sentOf:server]]))) [self _list];
}
- (void)server:(MLServer *)server isDoing:(NSString *)what {
    if (what) _doing[server.account.name] = what, [_failed removeObjectForKey:server.account.name];
    else [_doing removeObjectForKey:server.account.name];
    [self _status];
}

- (void)server:(MLServer *)server couldNot:(NSString *)what because:(NSString *)why {
    [self performSelector:@selector(_sorry:) withObject:[NSString stringWithFormat:[what isEqualToString:@"brought back"] ? @"The messages could not be %@. %@" : @"The messages could not be %@, and are where they were. %@", what, why] afterDelay:0];
}

- (void)server:(MLServer *)server left:(NSIndexSet *)uids in:(NSString *)path { if (server == _server && [path isEqualToString:_path]) _coming = uids; }

// One at a time: without a connection all of them fail.
- (void)_sorry:(NSString *)why {
    if (_asking) return;
    _asking = YES;
    NSRunAlertPanel(@"Mail", @"%@", @"OK", nil, nil, why);
    _asking = NO;
}

- (void)server:(MLServer *)server failed:(NSError *)error {
    [_doing removeObjectForKey:server.account.name];
    NSString *why = [error localizedDescription];
    _failed[server.account.name] = why;
    [self _status];
    // One question at a time.
    if (_asking) return;
    _asking = YES;
    BOOL again = NO;
    if ([error code] == MLErrorPassword) again = [_owner windowAsksPassword:server saying:why];
    else if ([error code] == MLErrorCertificate) {
        NSString *print = [error userInfo][MLErrorPrint];
        if ([print length] && NSRunAlertPanel(@"Server Not Known", @"%@\n\nSomebody could be in the middle and read your mail. If the server is yours, "
            @"compare its print:\n%@", @"Cancel", @"Trust It", nil, why, print) == NSAlertAlternateReturn) {
            [_owner windowTrusts:server print:print];
            again = YES;
        }
    }
    _asking = NO;
    if (again) { [server readMailboxes]; [server readMailbox:server == _server && _path ? _path : @"INBOX"]; }
}
@end
