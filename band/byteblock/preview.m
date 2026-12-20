#import <AppKit/AppKit.h>
#include "snow.h"

static void color(uint8_t level) {
    CGFloat value = grey[level] / 255.0;
    CGContextSetRGBFillColor(NSGraphicsContext.currentContext.CGContext, value, value, value, 1);
}

static NSRect boundsOf(Cell c) { return NSMakeRect(c.x, c.y, c.w, c.h); }

static void render(const Display *display) {
    color(0);
    NSRectFill(NSMakeRect(0, 0, WIDTH, HEIGHT));
    for (int y = 0; y < ROWS; ++y) {
        for (int x = 0; x < COLS;) {
            uint8_t level = display->pixels[y][x];
            int start = x++;
            while (x < COLS && display->pixels[y][x] == level) ++x;
            if (!level) continue;
            color(level);
            NSRectFill(NSMakeRect(start*SCALE, y*SCALE, (x-start)*SCALE, SCALE));
        }
    }
}

static void png(NSString *path, int w, int h, void (^paint)(void)) {
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    NSAffineTransform *flip = [NSAffineTransform transform];
    [flip translateXBy:0 yBy:h];
    [flip scaleXBy:1 yBy:-1];
    [flip concat];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:NSGraphicsContext.currentContext.CGContext flipped:YES];
    paint();
    [NSGraphicsContext restoreGraphicsState];
    NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![data writeToFile:path atomically:YES]) exit(1);
}

static void samples(NSString *folder) {
    for (int snow = 0; snow <= 1; ++snow) {
        NSString *name = snow ? @"snow.png" : @"states.png";
        png([folder stringByAppendingPathComponent:name], WIDTH * 4 + 36, HEIGHT, ^{
            color(1);
            NSRectFill(NSMakeRect(0, 0, WIDTH * 4 + 36, HEIGHT));
            Display display = { 0 };
            Snow pile = { 0 };
            for (int i = 0; i < 4; i++) {
                Countdown timer = INITIAL_TIMER;
                uint32_t time = 13 * MINUTE + (i == 3 ? 30000 : 0);
                if (snow) {
                    press(&timer, PRIMARY, 0);
                    time = timer.duration * (i+1) / 4;
                    expire(&timer, time);
                } else if (i == 1) {
                    beginTape(&timer, 72, 220, 0);
                    slide(&timer, 72, 220, HOLD_MS);
                    slide(&timer, 200, 220, 400);
                } else if (i >= 2) {
                    press(&timer, PRIMARY, 0);
                    if (i == 3) press(&timer, PRIMARY, time);
                }
                if (snow) snowfall(&display, &pile, &timer, time);
                else draw(&display, &timer, time, false);
                render(&display);
                CGContextTranslateCTM(NSGraphicsContext.currentContext.CGContext, WIDTH + 12, 0);
            }
        });
    }
    png([folder stringByAppendingPathComponent:@"overtime.png"], WIDTH * 4 + 36, HEIGHT, ^{
        color(1);
        NSRectFill(NSMakeRect(0, 0, WIDTH * 4 + 36, HEIGHT));
        Display display;
        Countdown timer = INITIAL_TIMER;
        press(&timer, PRIMARY, 0);
        const uint32_t elapsed[] = {0, HALF_MINUTE, 5 * MINUTE, 10 * MINUTE};
        for (int i = 0; i < 4; ++i) {
            uint32_t time = timer.duration + elapsed[i];
            expire(&timer, time);
            draw(&display, &timer, time, false);
            render(&display);
            CGContextTranslateCTM(NSGraphicsContext.currentContext.CGContext, WIDTH + 12, 0);
        }
    });
}

static uint32_t now(void) { return (uint32_t)(uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000); }

@interface BandView : NSView <NSWindowDelegate> {
    Countdown timer;
    Display screen;
    NSTimer *pulse;
    enum Action held;
    enum Phase pressedPhase;
}
@end

@implementation BandView
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) timer = (Countdown)INITIAL_TIMER;
    return self;
}
- (void)windowWillClose:(NSNotification *)note {
    (void)note;
    [NSApp terminate:nil];
}
- (void)refresh {
    bool moving = timer.phase == RUNNING || timer.phase == OVERTIME;
    if (moving && !pulse)
        pulse = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(step:) userInfo:nil repeats:YES];
    if (!moving) {
        [pulse invalidate];
        pulse = nil;
    }
    self.needsDisplay = YES;
}
- (void)step:(NSTimer *)sender {
    (void)sender;
    if (expire(&timer, now())) NSBeep();
    [self refresh];
}
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    draw(&screen, &timer, now(), false);
    render(&screen);
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    held = BUTTONS;
    pressedPhase = timer.phase;
    for (int i = 0; i < BUTTONS; ++i) {
        if (NSPointInRect(p, boundsOf(screen.cells[i]))) {
            held = (enum Action)i;
            return;
        }
    }
    if (timer.phase == SETUP && p.y >= TAPE_TOP && p.y < TAPE_BOTTOM && p.x >= EDGE && p.x < WIDTH-EDGE) {
        beginTape(&timer, (int)p.x, (int)p.y, now());
        [self refresh];
    }
}
- (void)mouseDragged:(NSEvent *)event {
    if (!timer.dragging) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    slide(&timer, (int)p.x, (int)p.y, now());
    [self refresh];
}
- (void)mouseUp:(NSEvent *)event {
    if (timer.dragging) {
        releaseTape(&timer, now());
    } else if (held != BUTTONS && timer.phase == pressedPhase) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        if (NSPointInRect(p, boundsOf(screen.cells[held])) && press(&timer, held, now())) NSBeep();
    }
    held = BUTTONS;
    [self refresh];
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2) {
            samples(@(argv[1]));
            return 0;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSRect frame = NSMakeRect(0, 0, WIDTH, HEIGHT);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        BandView *view = [[BandView alloc] initWithFrame:frame];
        window.releasedWhenClosed = NO;
        window.title = @"Minutape · Band preview";
        window.contentView = view;
        window.delegate = view;
        [window center];
        [window makeKeyAndOrderFront:nil];
        [NSApp activate];
        [NSApp run];
    }
    return 0;
}
