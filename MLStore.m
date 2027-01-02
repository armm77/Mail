// SPDX-License-Identifier: BSD-2-Clause
#import "MLStore.h"
#include <sqlite3.h>
#include <sys/stat.h>

@implementation MLMailbox
@end
@implementation MLSummary
@end

@implementation MLStore {
    sqlite3 *_db;
    NSRecursiveLock *_lock;
}

- (instancetype)initWithDirectory:(NSString *)directory {
    if ((self = [super init])) {
        _directory = [directory copy];
        _lock = [NSRecursiveLock new];
        // The mail is only for its owner.
        [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES
            attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
        chmod([directory fileSystemRepresentation], 0700);
        NSString *file = [directory stringByAppendingPathComponent:@"Index"];
        mode_t before = umask(077);
        int code = sqlite3_open_v2([file fileSystemRepresentation], &_db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, NULL);
        umask(before);
        if (code != SQLITE_OK) { NSLog(@"%@: %s", file, sqlite3_errmsg(_db)); return nil; }
        sqlite3_busy_timeout(_db, 5000);
        [self _do:@"PRAGMA journal_mode=WAL"];
        [self _do:@"CREATE TABLE IF NOT EXISTS box (number INTEGER PRIMARY KEY, path TEXT UNIQUE, delimiter TEXT, use TEXT, canopen INTEGER,"
            @" validity INTEGER DEFAULT 0, change INTEGER DEFAULT 0, place INTEGER)"];
        [self _do:@"CREATE TABLE IF NOT EXISTS message (box INTEGER, uid INTEGER, sender TEXT, receiver TEXT, subject TEXT, identifier TEXT,"
            @" date REAL, size INTEGER, isread INTEGER, flagged INTEGER, answered INTEGER, deleted INTEGER, parts INTEGER, PRIMARY KEY (box, uid)) WITHOUT ROWID"];
        // Those of before did not know of rules.
        __block BOOL rules = NO;
        [self _run:@"SELECT 1 FROM pragma_table_info('box') WHERE name='ruled'" with:nil row:^(sqlite3_stmt *s) { rules = YES; }];
        if (!rules) [self _do:@"ALTER TABLE box ADD COLUMN ruled INTEGER DEFAULT -1"];
        __block BOOL answers = NO;
        [self _run:@"SELECT 1 FROM pragma_table_info('message') WHERE name='answers'" with:nil row:^(sqlite3_stmt *s) { answers = YES; }];
        if (!answers) [self _do:@"ALTER TABLE message ADD COLUMN answers TEXT"];
        [self _do:@"CREATE TABLE IF NOT EXISTS brought (key TEXT)"];
        [self _do:@"CREATE INDEX IF NOT EXISTS bydate ON message (box, date DESC, uid DESC)"];
    }
    return self;
}

- (void)dealloc { if (_db) sqlite3_close(_db); }

// Every order: the values go apart, never inside the text.
- (void)_run:(NSString *)order with:(NSArray *)values row:(void (^)(sqlite3_stmt *))row {
    [_lock lock];
    sqlite3_stmt *s = NULL;
    if (sqlite3_prepare_v2(_db, [order UTF8String], -1, &s, NULL) != SQLITE_OK) NSLog(@"MLStore: %s: %@", sqlite3_errmsg(_db), order);
    else {
        int i = 0, code;
        for (id value in values) {
            i++;
            if ([value isKindOfClass:[NSString class]]) sqlite3_bind_text(s, i, [value UTF8String] ?: "", -1, SQLITE_TRANSIENT);
            else if (!strcmp([value objCType], @encode(double))) sqlite3_bind_double(s, i, [value doubleValue]);
            else sqlite3_bind_int64(s, i, [value longLongValue]);
        }
        while ((code = sqlite3_step(s)) == SQLITE_ROW) if (row) row(s);
        if (code != SQLITE_DONE) NSLog(@"MLStore: %s: %@", sqlite3_errmsg(_db), order);
        sqlite3_finalize(s);
    }
    [_lock unlock];
}
- (void)_do:(NSString *)order { [self _run:order with:nil row:nil]; }

- (void)_together:(void (^)(void))work {
    [_lock lock];
    [self _do:@"BEGIN"];
    work();
    [self _do:@"COMMIT"];
    [_lock unlock];
}

static NSString *Text(sqlite3_stmt *s, int i) { const char *t = (const char *)sqlite3_column_text(s, i); return t ? @(t) : @""; }

// MARK: - Mailboxes

- (NSArray *)_boxesWhere:(NSString *)where with:(NSArray *)values {
    NSMutableArray *all = [NSMutableArray array];
    [self _run:[NSString stringWithFormat:@"SELECT number, path, delimiter, use, canopen, validity, change, (SELECT count(*) FROM message WHERE box=number AND NOT deleted),"
        @" (SELECT count(*) FROM message WHERE box=number AND NOT deleted AND NOT isread), ruled FROM box %@ ORDER BY place", where] with:values row:^(sqlite3_stmt *s) {
        MLMailbox *box = [MLMailbox new];
        box.number = sqlite3_column_int64(s, 0);
        box.path = Text(s, 1), box.delimiter = Text(s, 2), box.use = Text(s, 3);
        box.canOpen = sqlite3_column_int(s, 4);
        box.validity = sqlite3_column_int64(s, 5), box.change = sqlite3_column_int64(s, 6);
        box.count = sqlite3_column_int64(s, 7), box.unread = sqlite3_column_int64(s, 8), box.ruled = sqlite3_column_int64(s, 9);
        [all addObject:box];
    }];
    return all;
}
- (NSArray *)mailboxes { return [self _boxesWhere:@"" with:nil]; }
- (MLMailbox *)mailboxAtPath:(NSString *)path { return [[self _boxesWhere:@"WHERE path=?" with:@[ path ]] firstObject]; }

- (void)setMailboxes:(NSArray *)mailboxes {
    [self _together:^{
        [self _do:@"UPDATE box SET place=-1"];
        int place = 0;
        for (MLMailbox *box in mailboxes)
            [self _run:@"INSERT INTO box (path, delimiter, use, canopen, place) VALUES (?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET"
                @" delimiter=excluded.delimiter, use=excluded.use, canopen=excluded.canopen, place=excluded.place"
                with:@[ box.path, box.delimiter ?: @"", box.use ?: @"", @(box.canOpen), @(place++) ] row:nil];
        for (MLMailbox *gone in [self _boxesWhere:@"WHERE place=-1" with:nil]) [self empty:gone];
        [self _do:@"DELETE FROM box WHERE place=-1"];
    }];
}

- (void)saveStateOf:(MLMailbox *)box {
    [self _run:@"UPDATE box SET validity=?, change=? WHERE number=?" with:@[ @(box.validity), @((long long)box.change), @(box.number) ] row:nil];
}

- (NSString *)_directoryOf:(MLMailbox *)box { return [_directory stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld", box.number]]; }
- (NSString *)_fileOf:(unsigned)uid in:(MLMailbox *)box {
    return [[self _directoryOf:box] stringByAppendingPathComponent:[NSString stringWithFormat:@"%u.eml", uid]];
}

- (void)empty:(MLMailbox *)box {
    [self _run:@"DELETE FROM message WHERE box=?" with:@[ @(box.number) ] row:nil];
    [self _run:@"UPDATE box SET validity=0, change=0, ruled=-1 WHERE number=?" with:@[ @(box.number) ] row:nil];
    box.validity = 0, box.change = 0, box.ruled = -1;
    if (box.number) [[NSFileManager defaultManager] removeItemAtPath:[self _directoryOf:box] error:NULL];
}

// MARK: - Messages

- (NSArray *)summariesIn:(MLMailbox *)box matching:(NSString *)words { return [self summariesIn:box matching:words or:nil]; }
- (NSArray *)summariesIn:(MLMailbox *)box matching:(NSString *)words or:(NSIndexSet *)uids {
    NSMutableArray *values = [NSMutableArray arrayWithObject:@(box.number)];
    NSMutableString *where = [NSMutableString string];
    for (NSString *word in [words componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
        if (![word length]) continue;
        [where appendString:[where length] ? @" AND " : @""];
        [where appendString:@"(sender || ' ' || receiver || ' ' || subject) LIKE ? ESCAPE '\\'"];
        NSString *safe = [word stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
        safe = [safe stringByReplacingOccurrencesOfString:@"%" withString:@"\\%"];
        safe = [safe stringByReplacingOccurrencesOfString:@"_" withString:@"\\_"];
        [values addObject:[NSString stringWithFormat:@"%%%@%%", safe]];
    }
    if (![where length]) return [self _summariesWhere:@"" with:values];
    // They are numbers. Of a great many, the newest ones: an order has a limit.
    NSMutableArray *those = [NSMutableArray array];
    for (NSUInteger uid = uids ? [uids lastIndex] : NSNotFound; uid != NSNotFound && [those count] < 50000; uid = [uids indexLessThanIndex:uid]) [those addObject:[NSString stringWithFormat:@"%lu", (unsigned long)uid]];
    return [self _summariesWhere:[NSString stringWithFormat:@" AND ((%@) OR uid IN (%@))", where, [those componentsJoinedByString:@","]] with:values];
}

- (NSArray *)summariesIn:(MLMailbox *)box after:(long long)uid { return [self _summariesWhere:@" AND uid>?" with:@[ @(box.number), @(uid) ]]; }

- (NSArray *)_summariesWhere:(NSString *)where with:(NSArray *)values {
    NSMutableArray *all = [NSMutableArray array];
    [self _run:[NSString stringWithFormat:@"SELECT uid, sender, receiver, subject, identifier, date, size, isread, flagged, answered, deleted, parts, answers"
        @" FROM message WHERE box=? AND NOT deleted%@ ORDER BY date DESC, uid DESC", where] with:values row:^(sqlite3_stmt *s) {
        MLSummary *m = [MLSummary new];
        m.uid = sqlite3_column_int64(s, 0);
        m.from = Text(s, 1), m.to = Text(s, 2), m.subject = Text(s, 3), m.identifier = Text(s, 4);
        m.date = sqlite3_column_double(s, 5), m.size = sqlite3_column_int64(s, 6);
        m.isRead = sqlite3_column_int(s, 7), m.isFlagged = sqlite3_column_int(s, 8), m.isAnswered = sqlite3_column_int(s, 9);
        m.isDeleted = sqlite3_column_int(s, 10), m.hasParts = sqlite3_column_int(s, 11);
        if (sqlite3_column_type(s, 12) != SQLITE_NULL) m.references = Text(s, 12);
        [all addObject:m];
    }];
    return all;
}

- (NSIndexSet *)uidsIn:(MLMailbox *)box {
    NSMutableIndexSet *all = [NSMutableIndexSet indexSet];
    [self _run:@"SELECT uid FROM message WHERE box=? ORDER BY uid" with:@[ @(box.number) ] row:^(sqlite3_stmt *s) { [all addIndex:sqlite3_column_int64(s, 0)]; }];
    return all;
}

- (void)addSummaries:(NSArray *)summaries to:(MLMailbox *)box {
    [self _together:^{
        for (MLSummary *m in summaries)
            [self _run:@"INSERT OR REPLACE INTO message (box, uid, sender, receiver, subject, identifier, date, size, isread, flagged, answered, deleted, parts, answers)"
                @" VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)" with:@[ @(box.number), @((long long)m.uid), m.from ?: @"", m.to ?: @"",
                m.subject ?: @"", m.identifier ?: @"", @((double)m.date), @((long long)m.size), @(m.isRead), @(m.isFlagged), @(m.isAnswered), @(m.isDeleted), @(m.hasParts), m.references ?: @"" ] row:nil];
    }];
}

- (void)setMarks:(NSArray *)summaries in:(MLMailbox *)box {
    [self _together:^{
        for (MLSummary *m in summaries)
            [self _run:@"UPDATE message SET isread=?, flagged=?, answered=?, deleted=? WHERE box=? AND uid=?" with:@[ @(m.isRead), @(m.isFlagged), @(m.isAnswered),
                @(m.isDeleted), @(box.number), @((long long)m.uid) ] row:nil];
    }];
}

- (NSIndexSet *)uidsWithoutReferencesIn:(MLMailbox *)box {
    NSMutableIndexSet *all = [NSMutableIndexSet indexSet];
    [self _run:@"SELECT uid FROM message WHERE box=? AND answers IS NULL" with:@[ @(box.number) ] row:^(sqlite3_stmt *s) { [all addIndex:sqlite3_column_int64(s, 0)]; }];
    return all;
}
- (void)setReferences:(NSArray *)summaries in:(MLMailbox *)box {
    [self _together:^{
        for (MLSummary *m in summaries) [self _run:@"UPDATE message SET answers=? WHERE box=? AND uid=?" with:@[ m.references ?: @"", @(box.number), @((long long)m.uid) ] row:nil];
    }];
}

- (void)removeUids:(NSIndexSet *)uids from:(MLMailbox *)box {
    [self _together:^{
        [uids enumerateIndexesUsingBlock:^(NSUInteger uid, BOOL *stop) {
            [self _run:@"DELETE FROM message WHERE box=? AND uid=?" with:@[ @(box.number), @((long long)uid) ] row:nil];
            [[NSFileManager defaultManager] removeItemAtPath:[self _fileOf:(unsigned)uid in:box] error:NULL];
        }];
    }];
}

- (NSIndexSet *)setMark:(MLMark)mark to:(BOOL)on of:(NSIndexSet *)uids in:(MLMailbox *)box {
    NSString *column = @[ @"isread", @"flagged", @"answered", @"deleted" ][mark];
    NSMutableIndexSet *other = [NSMutableIndexSet indexSet];
    [self _together:^{
        [uids enumerateIndexesUsingBlock:^(NSUInteger uid, BOOL *stop) {
            [self _run:[NSString stringWithFormat:@"SELECT uid FROM message WHERE box=? AND uid=? AND %@<>?", column] with:@[ @(box.number), @((long long)uid), @(on) ]
                row:^(sqlite3_stmt *s) { [other addIndex:uid]; }];
            if ([other containsIndex:uid]) [self _run:[NSString stringWithFormat:@"UPDATE message SET %@=? WHERE box=? AND uid=?", column] with:@[ @(on), @(box.number), @((long long)uid) ] row:nil];
        }];
    }];
    return other;
}

- (void)setRuled:(long long)uid of:(MLMailbox *)box { box.ruled = uid; [self _run:@"UPDATE box SET ruled=? WHERE number=?" with:@[ @(uid), @(box.number) ] row:nil]; }

// Some come without an identifier.
static NSString *Key(NSString *identifier, NSString *from, NSString *subject, double date, long long size) {
    return [identifier length] ? identifier : [NSString stringWithFormat:@"%@\n%@\n%.0f\n%lld", from, subject, date, size];
}
- (NSArray *)keysOf:(NSIndexSet *)uids in:(MLMailbox *)box {
    NSMutableArray *keys = [NSMutableArray array];
    [self _together:^{
        [uids enumerateIndexesUsingBlock:^(NSUInteger uid, BOOL *stop) {
            [self _run:@"SELECT identifier, sender, subject, date, size FROM message WHERE box=? AND uid=?" with:@[ @(box.number), @((long long)uid) ]
                row:^(sqlite3_stmt *s) { [keys addObject:Key(Text(s, 0), Text(s, 1), Text(s, 2), sqlite3_column_double(s, 3), sqlite3_column_int64(s, 4))]; }];
        }];
    }];
    return keys;
}
- (void)noteBrought:(NSArray *)keys { [self _together:^{ for (NSString *key in keys) [self _run:@"INSERT INTO brought VALUES (?)" with:@[ key ] row:nil]; }]; }
- (BOOL)wasBrought:(MLSummary *)m {
    NSString *key = Key(m.identifier, m.from, m.subject, m.date, m.size);
    __block BOOL was = NO;
    [self _run:@"SELECT 1 FROM brought WHERE key=?" with:@[ key ] row:^(sqlite3_stmt *s) { was = YES; }];
    if (was) [self _run:@"DELETE FROM brought WHERE rowid=(SELECT min(rowid) FROM brought WHERE key=?)" with:@[ key ] row:nil];
    return was;
}

- (NSDictionary *)placesOf:(NSString *)identifier {
    NSMutableDictionary *places = [NSMutableDictionary dictionary];
    if ([identifier length]) [self _run:@"SELECT path, uid FROM message JOIN box ON box.number=message.box WHERE identifier=? AND canopen" with:@[ identifier ] row:^(sqlite3_stmt *s) {
        NSString *path = Text(s, 0);
        if (!places[path]) places[path] = [NSMutableIndexSet indexSet];
        [places[path] addIndex:sqlite3_column_int64(s, 1)];
    }];
    return places;
}

- (NSData *)messageWithUid:(unsigned)uid in:(MLMailbox *)box { return [NSData dataWithContentsOfFile:[self _fileOf:uid in:box]]; }

- (void)saveMessage:(NSData *)raw uid:(unsigned)uid in:(MLMailbox *)box {
    [[NSFileManager defaultManager] createDirectoryAtPath:[self _directoryOf:box] withIntermediateDirectories:YES
        attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
    // Whole or not at all.
    NSString *file = [self _fileOf:uid in:box];
    [raw writeToFile:file atomically:YES];
    chmod([file fileSystemRepresentation], 0600);
}
@end
