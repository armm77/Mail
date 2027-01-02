// SPDX-License-Identifier: BSD-2-Clause
#import "MLCompleter.h"
#import "MLDraft.h"

enum { Most = 8, RowHeight = 17 };

NSRange MLPieceAt(NSString *text, NSUInteger cursor) {
    NSUInteger n = [text length], from = 0;
    NSCharacterSet *blank = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    if (cursor > n) return NSMakeRange(NSNotFound, 0);
    // A comma inside a name between quotes does not count.
    BOOL quoted = NO;
    for (NSUInteger i = 0; i < cursor; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '\\' && quoted) i++;
        else if (c == '"') quoted = !quoted;
        else if ((c == ',' || c == ';') && !quoted) from = i + 1;
    }
    for (NSUInteger i = cursor; i < n; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == ',' || c == ';') break;
        if (![blank characterIsMember:c]) return NSMakeRange(NSNotFound, 0);
    }
    while (from < cursor && [blank characterIsMember:[text characterAtIndex:from]]) from++;
    return NSMakeRange(from, cursor - from);
}

@interface MLCompleter ()
- (void)_put:(NSInteger)i;
@end

@interface MLCompleterView : NSView {
@public
    NSArray *people;
    NSInteger chosen;
    __weak MLCompleter *owner;
}
@end

@implementation MLCompleterView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)drawRect:(NSRect)rect {
    NSRect all = [self bounds];
    [[NSColor blackColor] set], NSRectFill(all);
    [[NSColor controlBackgroundColor] set], NSRectFill(NSInsetRect(all, 1, 1));
    NSMutableParagraphStyle *style = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    [style setLineBreakMode:NSLineBreakByTruncatingTail];
    NSDictionary *how = @{ NSFontAttributeName : [NSFont systemFontOfSize:12], NSForegroundColorAttributeName : [NSColor controlTextColor], NSParagraphStyleAttributeName : style };
    for (NSInteger i = 0; i < (NSInteger)[people count]; i++) {
        NSRect row = NSMakeRect(1, 1 + i * RowHeight, NSWidth(all) - 2, RowHeight);
        if (i == chosen) [[NSColor whiteColor] set], NSRectFill(row);
        NSDictionary *one = people[i];
        NSString *line = [one[@"name"] length] ? [NSString stringWithFormat:@"%@ <%@>", one[@"name"], one[@"address"]] : one[@"address"];
        [line drawInRect:NSInsetRect(row, 4, 1) withAttributes:how];
    }
}
- (NSInteger)_rowOf:(NSEvent *)event {
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger i = floor((p.y - 1) / RowHeight);
    return NSPointInRect(p, [self bounds]) && i >= 0 && i < (NSInteger)[people count] ? i : -1;
}
- (void)mouseDown:(NSEvent *)event { chosen = [self _rowOf:event]; [self setNeedsDisplay:YES]; }
- (void)mouseDragged:(NSEvent *)event { [self mouseDown:event]; }
- (void)mouseUp:(NSEvent *)event { NSInteger i = [self _rowOf:event]; if (i >= 0) [owner _put:i]; }
@end

@implementation MLCompleter {
    NSArray *_fields;
    MLAddressBook *_book;
    NSWindow *_list;
    MLCompleterView *_view;
    NSTextField *_field;
}

- (instancetype)initWithFields:(NSArray *)fields book:(MLAddressBook *)book {
    if ((self = [super init])) {
        _fields = [fields copy], _book = book;
        for (NSTextField *f in fields) [f setDelegate:self];
        NSWindow *window = [[fields firstObject] window];
        // It does not follow its field.
        for (NSString *name in @[ NSWindowDidResignKeyNotification, NSWindowDidMoveNotification, NSWindowWillMoveNotification, NSWindowDidResizeNotification, NSWindowDidMiniaturizeNotification ])
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_hide) name:name object:window];
    }
    return self;
}

- (void)stop {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    for (NSTextField *f in _fields) [f setDelegate:nil];
    [self _hide];
    [_list close];
    _list = nil;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (BOOL)_isShown { return _field != nil; }
- (void)_hide { if (_field) _field = nil, [_list orderOut:nil]; }

- (void)_showFor:(NSTextField *)field {
    NSTextView *editor = (NSTextView *)[field currentEditor];
    NSRange at = [editor selectedRange], piece = editor && !at.length ? MLPieceAt([editor string], at.location) : NSMakeRange(NSNotFound, 0);
    if (!piece.length) { [self _hide]; return; }
    NSString *words = [[editor string] substringWithRange:piece];
    // Those that are there already are not offered, in this field or in the others.
    NSMutableSet *there = [NSMutableSet set];
    for (NSTextField *f in _fields) {
        NSString *text = f == field ? [[editor string] stringByReplacingCharactersInRange:piece withString:@""] : [f stringValue];
        for (NSDictionary *one in MLPeople(text)) [there addObject:[one[@"address"] lowercaseString]];
    }
    NSMutableArray *people = [NSMutableArray array];
    for (NSDictionary *one in [_book peopleFor:words most:Most + [there count]])
        if (![there containsObject:[one[@"address"] lowercaseString]] && [people count] < Most) [people addObject:one];
    // One that is whole already needs no help.
    if (![people count] || ([people count] == 1 && [people[0][@"address"] caseInsensitiveCompare:words] == NSOrderedSame)) { [self _hide]; return; }
    NSRect r = [field convertRect:[field bounds] toView:nil];
    r.origin = [[field window] convertBaseToScreen:r.origin];
    CGFloat high = [people count] * RowHeight + 2;
    r = NSMakeRect(NSMinX(r), NSMinY(r) - high, NSWidth(r), high);
    // Above, if it does not fit below.
    if (NSMinY(r) < 0) r.origin.y += high + NSHeight([field frame]);
    if (!_list) {
        _list = [[NSWindow alloc] initWithContentRect:r styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
        [_list setReleasedWhenClosed:NO], [_list setLevel:NSPopUpMenuWindowLevel], [_list setExcludedFromWindowsMenu:YES];
        _view = [[MLCompleterView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(r), high)];
        _view->owner = self;
        [_list setContentView:_view];
    }
    _view->people = people;
    // With a whole address being written by hand nothing is chosen, or Tab would change it for another one.
    NSRange place = [words rangeOfString:@"@"];
    _view->chosen = place.length && [words rangeOfString:@"." options:0 range:NSMakeRange(place.location, [words length] - place.location)].length ? -1 : 0;
    [_list setFrame:r display:YES];
    [_view setNeedsDisplay:YES];
    if (_field != field) _field = field, [_list orderFront:nil];
}

- (void)_put:(NSInteger)i {
    NSTextView *editor = (NSTextView *)[_field currentEditor];
    NSRange piece = editor ? MLPieceAt([editor string], [editor selectedRange].location) : NSMakeRange(NSNotFound, 0);
    if (!piece.length || i < 0 || i >= (NSInteger)[_view->people count]) { [self _hide]; return; }
    NSDictionary *one = _view->people[i];
    NSString *after = [[editor string] substringFromIndex:NSMaxRange(piece)], *put = MLPerson(one[@"name"], one[@"address"]);
    // Ready for the next one.
    if (![[after stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length]) put = [put stringByAppendingString:@", "];
    [self _hide];
    if (![editor shouldChangeTextInRange:piece replacementString:put]) return;
    [editor replaceCharactersInRange:piece withString:put];
    [editor setSelectedRange:NSMakeRange(piece.location + [put length], 0)];
    [editor didChangeText];
}

- (void)controlTextDidChange:(NSNotification *)notification { [self _showFor:[notification object]]; }
- (void)controlTextDidEndEditing:(NSNotification *)notification { [self _hide]; }

- (BOOL)control:(NSControl *)control textView:(NSTextView *)editor doCommandBySelector:(SEL)what {
    if (![self _isShown]) return NO;
    NSInteger count = [_view->people count];
    if (sel_isEqual(what, @selector(moveDown:))) _view->chosen = (_view->chosen + 1) % count;
    else if (sel_isEqual(what, @selector(moveUp:))) _view->chosen = _view->chosen > 0 ? _view->chosen - 1 : count - 1;
    else if (sel_isEqual(what, @selector(cancelOperation:)) || sel_isEqual(what, @selector(complete:))) { [self _hide]; return YES; }
    else if ((sel_isEqual(what, @selector(insertNewline:)) || sel_isEqual(what, @selector(insertTab:))) && _view->chosen >= 0) { [self _put:_view->chosen]; return YES; }
    else {
        // The cursor goes to another place.
        if ([NSStringFromSelector(what) hasPrefix:@"move"]) [self _hide];
        return NO;
    }
    [_view setNeedsDisplay:YES];
    return YES;
}
@end
