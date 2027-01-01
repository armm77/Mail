// SPDX-License-Identifier: BSD-2-Clause
#import "MLTable.h"

@implementation MLTable {
    // From where Shift counts.
    NSInteger _first;
}

// Without modifiers, the row that is pressed is chosen at once, and can be dragged to any side. Shift takes as far as
// the row, and Control or Command add it or take it away.
- (void)mouseDown:(NSEvent *)event {
    NSInteger row = [self rowAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];
    NSUInteger keys = [event modifierFlags] & (NSShiftKeyMask | NSControlKeyMask | NSCommandKeyMask);
    if (row < 0 || row >= [self numberOfRows] || [event clickCount] > 1) { [super mouseDown:event]; return; }
    NSIndexSet *one = [NSIndexSet indexSetWithIndex:row];
    if (!keys) {
        _first = row;
        if (![self isRowSelected:row]) [self selectRowIndexes:one byExtendingSelection:NO];
        [super mouseDown:event];
        return;
    }
    if (keys & NSShiftKeyMask) {
        // It may have been chosen with the keyboard.
        if (![self isRowSelected:_first]) _first = [self selectedRow] < 0 ? row : [self selectedRow];
        [self selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(MIN(_first, row), labs(row - _first) + 1)] byExtendingSelection:NO];
        return;
    }
    // AppKit does not draw again the one that is taken away.
    if ([self isRowSelected:row]) [self deselectRow:row], [self setNeedsDisplayInRect:[self rectOfRow:row]];
    else _first = row, [self selectRowIndexes:one byExtendingSelection:YES];
}

- (void)awakeFromNib { [self setVerticalMotionCanBeginDrag:YES]; }
@end
