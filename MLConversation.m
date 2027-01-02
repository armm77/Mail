// SPDX-License-Identifier: BSD-2-Clause
#import "MLConversation.h"

static NSUInteger Root(NSUInteger *over, NSUInteger i) {
    while (over[i] != i) i = over[i] = over[over[i]];
    return i;
}

NSArray *MLConversations(NSArray *summaries) {
    NSUInteger n = [summaries count], i = 0;
    NSMutableArray *all = [NSMutableArray array];
    if (!n) return all;
    NSUInteger *over = malloc(n * sizeof *over);
    for (i = 0; i < n; i++) over[i] = i;
    // Two that name the same message go together, even if that one is not here.
    NSMutableDictionary *names = [NSMutableDictionary dictionaryWithCapacity:n * 2];
    i = 0;
    for (MLSummary *m in summaries) {
        void (^name)(NSString *) = ^(NSString *word) {
            if ([word length] < 3) return;
            NSNumber *other = names[word];
            if (!other) { names[word] = @(i); return; }
            NSUInteger a = Root(over, i), b = Root(over, [other unsignedIntegerValue]);
            if (a != b) over[MAX(a, b)] = MIN(a, b);
        };
        name(m.identifier);
        if ([m.references length]) for (NSString *word in [m.references componentsSeparatedByString:@" "]) name(word);
        i++;
    }
    NSMutableArray *of = [NSMutableArray arrayWithCapacity:n];
    i = 0;
    for (MLSummary *m in summaries) {
        NSUInteger root = Root(over, i);
        // The root is always the first of them.
        if (root == i) { NSMutableArray *one = [NSMutableArray arrayWithObject:m]; [all addObject:one], [of addObject:one]; }
        else [of[root] addObject:m], [of addObject:[NSNull null]];
        i++;
    }
    free(over);
    return all;
}

NSString *MLReferences(NSString *references, NSString *answers) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *text in @[ references ?: @"", answers ?: @"" ]) {
        NSUInteger from = 0;
        while (from < [text length]) {
            NSRange a = [text rangeOfString:@"<" options:0 range:NSMakeRange(from, [text length] - from)];
            if (!a.length) break;
            NSRange b = [text rangeOfString:@">" options:0 range:NSMakeRange(a.location, [text length] - a.location)];
            if (!b.length) break;
            from = NSMaxRange(b);
            NSString *word = [text substringWithRange:NSMakeRange(a.location, from - a.location)];
            // Some are cut in two lines.
            word = [[word componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString:@""];
            if ([word length] > 2 && [word length] < 1000 && ![all containsObject:word]) [all addObject:word];
            if ([all count] > 40) [all removeObjectAtIndex:1];
        }
    }
    return [all componentsJoinedByString:@" "];
}

const CGFloat MLFoldWidth = 14;

@implementation MLNameCell
- (void)drawInteriorWithFrame:(NSRect)r inView:(NSView *)view {
    r.origin.x += _indent, r.size.width -= _indent;
    if (_fold != MLFoldNone) {
        CGFloat x = floor(NSMinX(r)) - MLFoldWidth + 4.5, y = floor(NSMidY(r)) + .5;
        NSBezierPath *p = [NSBezierPath bezierPath];
        if (_fold == MLFoldClosed) [p moveToPoint:NSMakePoint(x, y - 4)], [p lineToPoint:NSMakePoint(x + 6, y)], [p lineToPoint:NSMakePoint(x, y + 4)];
        else {
            CGFloat down = [view isFlipped] ? 1 : -1;
            [p moveToPoint:NSMakePoint(x - 1, y - 3 * down)], [p lineToPoint:NSMakePoint(x + 7, y - 3 * down)], [p lineToPoint:NSMakePoint(x + 3, y + 3 * down)];
        }
        [p closePath];
        [[NSColor controlTextColor] set];
        [p fill];
        NSDictionary *look = @{ NSFontAttributeName : [self font] ?: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName : [NSColor controlTextColor] };
        NSString *many = [NSString stringWithFormat:@"%lu", (unsigned long)_count];
        NSSize size = [many sizeWithAttributes:look];
        if (r.size.width > size.width + 30) {
            r.size.width -= size.width + 6;
            [many drawAtPoint:NSMakePoint(NSMaxX(r) + 2, floor(NSMidY(r) - size.height / 2)) withAttributes:look];
        }
    }
    [super drawInteriorWithFrame:r inView:view];
}
@end
