// SPDX-License-Identifier: BSD-2-Clause
#import "MLPage.h"
#import <GNUstepGUI/GSDisplayServer.h>
#include <X11/Xlib.h>
#include <errno.h>
#include <signal.h>
#include <unistd.h>

BOOL MLPageHasOutside(NSString *html) {
    static NSRegularExpression *outside;
    if (!outside) outside = [NSRegularExpression regularExpressionWithPattern:
        @"(?:\\b(?:src|srcset|background|poster)\\s*=\\s*[\"']?\\s*|url\\(\\s*(?:[\"']|&quot;|&#39;)?\\s*)(?:https?:)?//"
        options:NSRegularExpressionCaseInsensitive error:NULL];
    return [html length] && [outside firstMatchInString:html options:0 range:NSMakeRange(0, [html length])];
}

// What the message may do goes before what it says, that cannot undo it.
static NSData *Guarded(NSString *html, BOOL pictures) {
    NSString *rules = [NSString stringWithFormat:@"<meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; "
        @"img-src cid: data:%@; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'%@\"><meta name=\"referrer\" content=\"no-referrer\">",
        pictures ? @" https:" : @"", pictures ? @"; upgrade-insecure-requests" : @""];
    // What could reach somebody without asking for anything, like the preconnect of a link, is not for those rules: the
    // name is changed, here and inside of others, and nothing is taken out that could join what was apart.
    static NSRegularExpression *reaches;
    if (!reaches) reaches = [NSRegularExpression regularExpressionWithPattern:@"<(?=(?:link|iframe|frame|frameset|object|embed|portal|fencedframe)\\b)" options:NSRegularExpressionCaseInsensitive error:NULL];
    html = [reaches stringByReplacingMatchesInString:html options:0 range:NSMakeRange(0, [html length]) withTemplate:@"<x-"];
    // The kind of document stays the first, because it changes how it is drawn.
    NSUInteger at = 0;
    NSRange type = [html rangeOfString:@"^\\s*<!doctype[^>]*>" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
    if (type.location == 0 && type.length) at = NSMaxRange(type);
    return [[NSString stringWithFormat:@"%@%@%@", [html substringToIndex:at], rules, [html substringFromIndex:at]] dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
}

static NSString *Base64(NSData *data) { return [data base64EncodedStringWithOptions:0] ?: @""; }

@implementation MLPage {
    NSTask *_task;
    NSFileHandle *_news;
    int _orders;
    // A message may be long: the window does not wait until it goes through.
    NSOperationQueue *_line;
    NSMutableData *_pending;
    int _number, _times;
    Window _box, _plug;
}

+ (NSString *)_program { return [[NSBundle mainBundle] pathForResource:@"MailEngine" ofType:nil]; }
+ (BOOL)isAvailable { return [self _program] != nil; }

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _orders = -1;
        _line = [NSOperationQueue new];
        [_line setMaxConcurrentOperationCount:1];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

// MARK: - The program

- (void)_start {
    if (_task) return;
    // Its end is known by reading.
    signal(SIGPIPE, SIG_IGN);
    NSPipe *orders = [NSPipe pipe], *news = [NSPipe pipe];
    _task = [NSTask new];
    [_task setLaunchPath:[MLPage _program]];
    [_task setStandardInput:orders];
    [_task setStandardOutput:news];
    _pending = [NSMutableData data];
    _news = [news fileHandleForReading];
    _orders = dup([[orders fileHandleForWriting] fileDescriptor]);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_received:) name:NSFileHandleReadCompletionNotification object:_news];
    [self _wait];
    @try { [_task launch]; } @catch (NSException *e) { NSLog(@"The messages will be seen as words: %@", e); [self _ended]; return; }
    // Only the program may hold its ends, or its death would not be known.
    [[orders fileHandleForReading] closeFile], [[orders fileHandleForWriting] closeFile], [[news fileHandleForWriting] closeFile];
}

- (void)_wait { [_news readInBackgroundAndNotifyForModes:@[ NSDefaultRunLoopMode, NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode ]]; }

- (void)_order:(NSString *)first, ... {
    NSMutableArray *parts = [NSMutableArray array];
    va_list list;
    va_start(list, first);
    for (NSString *part = first; part; part = va_arg(list, NSString *)) [parts addObject:part];
    va_end(list);
    int to = _orders;
    if (to < 0) return;
    NSData *data = [[[parts componentsJoinedByString:@"\t"] stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    [_line addOperationWithBlock:^{
        const char *bytes = [data bytes];
        for (NSUInteger done = 0; done < [data length];) {
            ssize_t n = write(to, bytes + done, [data length] - done);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) return;
            done += n;
        }
    }];
}

- (void)_received:(NSNotification *)notification {
    if ([notification object] != _news) return;
    NSData *data = [[notification userInfo] objectForKey:NSFileHandleNotificationDataItem];
    if (![data length]) { [self _ended]; return; }
    [_pending appendData:data];
    NSString *all = [[NSString alloc] initWithData:_pending encoding:NSUTF8StringEncoding];
    NSRange last = [all rangeOfString:@"\n" options:NSBackwardsSearch];
    [self _wait];
    if (!last.length) return;
    NSString *whole = [all substringToIndex:last.location];
    [_pending setData:[[all substringFromIndex:NSMaxRange(last)] dataUsingEncoding:NSUTF8StringEncoding]];
    for (NSString *line in [whole componentsSeparatedByString:@"\n"]) {
        NSArray *parts = [line componentsSeparatedByString:@"\t"];
        if ([parts count] < 2) continue;
        NSString *what = parts[0], *value = parts[1];
        if ([what isEqualToString:@"plug"]) [self _plugged:strtoul([value UTF8String], NULL, 10)];
        else if ([what isEqualToString:@"focus"]) { if (![NSApp modalWindow]) { [[self window] makeKeyAndOrderFront:nil]; [[self window] makeFirstResponder:self]; } }
        else if ([what isEqualToString:@"hover"]) [_owner page:self points:value];
        // Not in the middle of a question.
        else if ([what isEqualToString:@"link"] && ![NSApp modalWindow] && ![self isHidden]) [_owner page:self opens:value];
    }
}

- (void)_ended {
    if (!_task) return;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSFileHandleReadCompletionNotification object:_news];
    // If it broke, those it had started may still be there.
    if ([_task processIdentifier] > 1) killpg([_task processIdentifier], SIGKILL);
    [_news closeFile];
    [self _closeOrders];
    _news = nil, _task = nil;
    [self _detach];
    _times++;
    [_owner pageEnded:self];
}

- (void)_closeOrders {
    int to = _orders;
    _orders = -1;
    // After what is still being written, or the number could be already of another file.
    if (to >= 0) [_line addOperationWithBlock:^{ close(to); }];
}

- (void)stop { _owner = nil; [self _closeOrders]; }

- (void)showMessage:(MLMessage *)message pictures:(BOOL)pictures {
    // One that ends again and again does not start any more.
    if (_times > 3) { [_owner pageEnded:self]; return; }
    [self _start];
    if (!_task) return;
    [self _attach];
    NSString *number = [NSString stringWithFormat:@"%d", ++_number];
    for (MLPart *part in message.parts) {
        if (![part.identifier length] || ![[part.type lowercaseString] hasPrefix:@"image/"]) continue;
        NSString *type = [[[part.type lowercaseString] componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"; \t\r\n"]] firstObject];
        [self _order:@"part", number, Base64([part.identifier dataUsingEncoding:NSUTF8StringEncoding]), type, Base64(part.data), nil];
    }
    [self _order:@"show", number, pictures ? @"1" : @"0", Base64(Guarded(message.html, pictures)), nil];
}

// MARK: - Its window, inside this one

// The orders of XEmbed that a window gives to what it holds.
enum { Embedded = 0, Active = 1, Inactive = 2, TakeFocus = 4, LoseFocus = 5 };

- (Display *)_display { return (Display *)[GSCurrentServer() serverDevice]; }

- (Window)_parent {
    NSInteger number = [[self window] windowNumber];
    return number > 0 ? (Window)(uintptr_t)[GSCurrentServer() windowDevice:number] : 0;
}

// In the coordinates of X: from the top left corner of the window's contents.
- (XRectangle)_area {
    NSRect r = [self convertRect:[self bounds] toView:nil];
    float left = 0, right = 0, top = 0, bottom = 0;
    [GSCurrentServer() styleoffsets:&left :&right :&top :&bottom :[[self window] styleMask]];
    CGFloat height = NSHeight([[self window] frame]) - top;
    return (XRectangle){ .x = NSMinX(r) - left, .y = height - NSMaxY(r), .width = MAX(1, NSWidth(r)), .height = MAX(1, NSHeight(r)) };
}

- (void)_attach {
    Window parent = _box ? 0 : [self _parent];
    if (!parent) return;
    XRectangle r = [self _area];
    Display *display = [self _display];
    _box = XCreateSimpleWindow(display, parent, r.x, r.y, r.width, r.height, 0, 0, WhitePixel(display, DefaultScreen(display)));
    if (![self isHidden]) XMapWindow(display, _box);
    // The program looks for it from its own connection.
    XSync(display, False);
    [self _order:@"attach", [NSString stringWithFormat:@"%lu", _box], nil];
}

- (void)_detach {
    if (_box) XDestroyWindow([self _display], _box), XFlush([self _display]);
    _box = _plug = 0;
}

- (void)_plugged:(unsigned long)plug {
    if (!_box) return;
    _plug = plug;
    [self _place];
    XMapWindow([self _display], _plug);
    [self _embed:Embedded];
    if ([[self window] isKeyWindow]) [self _embed:Active];
    if ([[self window] firstResponder] == self) [self _embed:TakeFocus];
}

- (void)_embed:(long)message {
    if (!_plug) return;
    Display *display = [self _display];
    XEvent event = { 0 };
    event.xclient.type = ClientMessage;
    event.xclient.window = _plug;
    event.xclient.message_type = XInternAtom(display, "_XEMBED", False);
    event.xclient.format = 32;
    event.xclient.data.l[0] = CurrentTime;
    event.xclient.data.l[1] = message;
    if (message == Embedded) event.xclient.data.l[3] = _box;
    XSendEvent(display, _plug, False, NoEventMask, &event);
    XFlush(display);
}

- (void)_place {
    if (!_box) return;
    XRectangle r = [self _area];
    XMoveResizeWindow([self _display], _box, r.x, r.y, r.width, r.height);
    if (_plug) XMoveResizeWindow([self _display], _plug, 0, 0, r.width, r.height);
    XFlush([self _display]);
}

- (void)setHidden:(BOOL)hidden {
    if (hidden == [self isHidden]) return;
    if (hidden && [[self window] firstResponder] == self) [[self window] makeFirstResponder:nil];
    [super setHidden:hidden];
    if (!_box) return;
    if (hidden) XUnmapWindow([self _display], _box);
    else XMapWindow([self _display], _box);
    XFlush([self _display]);
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (![self window]) return;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(_active:) name:NSWindowDidBecomeKeyNotification object:[self window]];
    [center addObserver:self selector:@selector(_inactive:) name:NSWindowDidResignKeyNotification object:[self window]];
    // Also when it is what holds it that moves, as with the bars of the window.
    for (NSView *v = self; v; v = [v superview]) {
        [v setPostsFrameChangedNotifications:YES];
        [center addObserver:self selector:@selector(_moved:) name:NSViewFrameDidChangeNotification object:v];
    }
}

- (void)_moved:(NSNotification *)notification { [self _place]; }

- (void)_active:(NSNotification *)notification {
    [self _embed:Active];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_takeKeys) object:nil];
    [self performSelector:@selector(_takeKeys) withObject:nil afterDelay:.05];
}
- (void)_inactive:(NSNotification *)notification { [self _embed:Inactive]; }

// AppKit asks for the focus with the time of the last event it saw, and those of the message it does not see:
// X takes it for an old request, and the keys would go on to the window that had them.
- (void)_takeKeys {
    Window wanted = [self _parent], now = 0;
    int revert = 0;
    XWindowAttributes state;
    if (!wanted || ![[self window] isKeyWindow]) return;
    XGetInputFocus([self _display], &now, &revert);
    if (now == wanted || !XGetWindowAttributes([self _display], wanted, &state) || state.map_state != IsViewable) return;
    XSetInputFocus([self _display], wanted, RevertToParent, CurrentTime);
    XFlush([self _display]);
}

- (BOOL)isOpaque { return YES; }
- (void)drawRect:(NSRect)rect { [[NSColor whiteColor] set]; NSRectFill(rect); }

// MARK: - Keyboard

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { [self _embed:TakeFocus]; return YES; }
- (BOOL)resignFirstResponder { [self _embed:LoseFocus]; return YES; }

// X gives the keys to the window of Mail: they go on to the message as they came.
- (void)_send:(NSEvent *)event type:(int)type {
    if (!_plug) return;
    Display *display = [self _display];
    Window root, child;
    int a, b, x, y;
    unsigned mask = 0;
    XQueryPointer(display, _box, &root, &child, &a, &b, &x, &y, &mask);
    XEvent key = { 0 };
    key.xkey.type = type;
    key.xkey.display = display;
    key.xkey.window = _plug;
    key.xkey.root = root;
    key.xkey.time = [event timestamp] * 1000;
    key.xkey.keycode = [event keyCode];
    // The buttons of the mouse are not of the keyboard.
    key.xkey.state = mask & ~(Button1Mask | Button2Mask | Button3Mask | Button4Mask | Button5Mask);
    key.xkey.same_screen = True;
    XSendEvent(display, _plug, False, NoEventMask, &key);
    XFlush(display);
}
- (void)keyDown:(NSEvent *)event { [self _send:event type:KeyPress]; }
- (void)keyUp:(NSEvent *)event { [self _send:event type:KeyRelease]; }

- (void)copy:(id)sender { [self _order:@"edit", @"Copy", nil]; }
- (void)selectAll:(id)sender { [self _order:@"edit", @"SelectAll", nil]; }

@end
