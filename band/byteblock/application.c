#define INSTALL_BUILD "27"
#include "launcher.h"
#include "display.h"

enum { ALERT_SECONDS = 2 };
static const RunningIcon running = {
    .key = APP_ID << 16, .priority = 3, .icon = "/data/fbminute.png",
    .tap = openRunningApp, .draw = drawRunningIcon
};
static Countdown session = INITIAL_TIMER;
static LoopTimer deadline;
static enum AlertResult delivery;
static bool initialized;
static Timer *frames;
static Widget *root, *image, *ruler, *widgets[BUTTONS];
_Static_assert(TAPE_WIDTH == COLS * SCALE, "ruler geometry");
static Display screen;
static uint32_t pixels[HEIGHT][COLS];
static const Image bitmap = {
    .magic = 0x19, .format = 0x06, .width = WIDTH, .height = HEIGHT, .stride = WIDTH,
    .bytes = sizeof pixels, .pixels = pixels
};
static bool layoutValid;
static enum Phase layoutPhase;
static enum Action held = BUTTONS;
static bool visible, timerError;

static void paint(uint32_t now) {
    if (!visible) return;
    draw(&screen, &session, now, timerError);
    if (!layoutValid || session.phase != layoutPhase) {
        held = BUTTONS;
        if (session.phase == SETUP) clearFlag(ruler, HIDDEN);
        else addFlag(ruler, HIDDEN);
        for (int i = 0; i < BUTTONS; ++i) {
            const Cell *c = &screen.cells[i];
            if (!c->w) {
                addFlag(widgets[i], HIDDEN);
                continue;
            }
            resize(widgets[i], c->w, c->h);
            alignWidget(widgets[i], TOP_LEFT, c->x, c->y);
            clearFlag(widgets[i], HIDDEN);
        }
        layoutPhase = session.phase;
    }
    bool changed = !layoutValid;
    layoutValid = true;
    for (int y = 0; y < ROWS; ++y) {
        for (int x = 0; x < COLS; ++x) {
            uint32_t block = grey[screen.pixels[y][x]] * 0x01010101u;
            if (pixels[y*SCALE][x] == block) continue;
            for (int j = 0; j < SCALE; ++j) pixels[y*SCALE+j][x] = block;
            changed = true;
        }
    }
    if (changed) imageSource(image, &bitmap);
}

static void cancel(Timer **timer) {
    if (*timer) dropTimer(*timer);
    *timer = NULL;
}

static void tapAlert(Event *event) {
    static Navigation mainPage = { .app = APP_ID };
    switch (finishTap(&session, eventData(event), frontReminder(), firstReminder())) {
    case OPEN_TAPE:
        reminderNavigate(running.key, &mainPage);
        break;
    case DISMISS_ONLY:
        reminderCancel(running.key);
        break;
    case IGNORE_TAP:
        break;
    }
}

static void showReminder(Reminder *alert, Widget *parent, uint32_t data) {
    (void)data;
    // The front reminder's create callback precedes synchronous motor dispatch.
    if (frontReminder() == alert) {
        prepareAlarm();
        delivery = UNUSED;
    } else {
        delivery = COVERED;
    }
    if (!parent) return;
    if (record[2] == 'K') report('S');
    else if (record[2] == 'G') report('J');
    Widget *panel = makeBox(parent, NULL);
    if (!panel) return;
    resize(panel, WIDTH, HEIGHT);
    alignWidget(panel, CENTER, 0, 0);
    background(panel, 0, 0);
    opacity(panel, 255, 0);
    clearFlag(panel, SCROLLABLE);
    addFlag(panel, CLICKABLE);
    addEvent(panel, tapAlert, CLICKED, alert);
    Widget *label = makeLabel(panel);
    if (!label) return;
    clearFlag(label, CLICKABLE);
    labelText(label, "Minutape\nTime's up\nTap to open");
    alignWidget(label, CENTER, 0, 0);
}

static void refresh(Timer *timer);

static void renderPage(uint32_t now) {
    if (!visible) return;
    if (!frames) {
        uint32_t next = nextFrameDelay(&session, now);
        if (next) {
            frames = makeTimer(refresh, next, NULL);
            timerError = !frames;
        }
    }
    paint(now);
}

static void feedback(void) {
    static const Vibration tick = { 0 };
    vibrate(&tick);
}

static bool schedule(Timeout callback, uint32_t delay) {
    void *loop = uiLoop;
    if (!loop) return false;
    if (!initialized) {
        if (loopTimerInit(loop, &deadline) != 0) return false;
        initialized = true;
    }
    updateLoopTime(loop);
    return loopTimerStart(&deadline, callback, delay, 0) == 0;
}

static void overtimeTick(LoopTimer *timer);

static void scheduleOvertime(bool fromTick) {
    if (session.phase != OVERTIME) return;
    uint32_t now = (uint32_t)elapsedMillis();
    bool due = takeOvertimePulse(&session, now);
    if (!schedule(overtimeTick, session.nextPulse - now)) {
        report('F');
        bandLog(3, "Minutape: overtime tick unavailable");
    }
    if (fromTick && due) feedback();
}

static void overtimeTick(LoopTimer *timer) {
    (void)timer;
    scheduleOvertime(true);
}

static void startOvertime(bool fromDeadline) {
    uint32_t now = (uint32_t)elapsedMillis();
    loopTimerStop(&deadline);
    cancel(&frames);
    delivery = NOT_CREATED;
    static Reminder alert;
    reminderID(&alert, running.key);
    reminderLevel(&alert, 1);
    reminderKind(&alert, 12);
    reminderVibrate(&alert, 12, 1);
    reminderInQuiet(&alert, 1);
    reminderInSleep(&alert, 1);
    reminderInMute(&alert, 1);
    reminderOffWrist(&alert, 1);
    reminderLife(&alert, ALERT_SECONDS);
    reminderScreen(&alert, ALERT_SECONDS);
    reminderCreate(&alert, showReminder);
    report(fromDeadline ? 'K' : 'G');
    int result = reminderStart(&alert);
    if (delivery == UNUSED) {
        if (alarmPending()) setAlarmPending(0);
        else delivery = DISPATCHED;
    }
    if (!result) {
        delivery = REFUSED;
        report('Q');
    }
    bandLog(6, "Minutape: finish code=%d", finishCode(fromDeadline, session.anchor, now, delivery));
    scheduleOvertime(false);
    renderPage((uint32_t)elapsedMillis());
}

static void timeout(LoopTimer *timer) {
    (void)timer;
    if (deadlineFired(&session)) startOvertime(true);
}

static bool arm(void) {
    if (!schedule(timeout, session.left)) return false;
    report('W');
    addRunningIcon(&running);
    return true;
}

static void show(void) {
    visible = true;
    uint32_t now = (uint32_t)elapsedMillis();
    if (expire(&session, now)) startOvertime(false);
    else renderPage(now);
}

static void refresh(Timer *timer) {
    if (timer != frames) return;
    cancel(&frames);
    if (visible) show();
}

static void lost(Event *event) {
    (void)event;
    held = BUTTONS;
    if (!session.dragging) return;
    session.dragging = false;
    paint(0);
}

static void tapeTouch(Event *event) {
    if (!visible || session.phase != SETUP) return;
    uintptr_t code = (uintptr_t)eventData(event);
    uint32_t now = (uint32_t)elapsedMillis();
    if (code == RELEASED) {
        if (!session.dragging) return;
        if (releaseTape(&session, now)) feedback();
        paint(0);
        return;
    }
    void *input = activeInput();
    if (!input) {
        lost(event);
        return;
    }
    Point point;
    inputPoint(input, &point);
    if (code == PRESSED) {
        held = BUTTONS;
        beginTape(&session, point.x, point.y, now);
        return;
    } else if (session.dragging) {
        int previous = session.position;
        bool engaged = session.engaged;
        if (slide(&session, point.x, point.y, now)) feedback();
        if (engaged == session.engaged && previous == session.position) return;
    } else return;
    paint(0);
}

static void touched(Event *event) {
    if (visible && !session.dragging) held = (enum Action)(uintptr_t)eventData(event);
}

static void released(Event *event) {
    if (!visible) return;
    enum Action action = held;
    held = BUTTONS;
    if (action == BUTTONS || (uintptr_t)eventData(event) != (uintptr_t)action) return;
    uint32_t now = (uint32_t)elapsedMillis();
    enum Phase previous = session.phase;
    if (press(&session, action, now)) {
        startOvertime(false);
        return;
    }
    timerError = false;
    if (session.phase != RUNNING) {
        if (previous == RUNNING || previous == OVERTIME) {
            loopTimerStop(&deadline);
            dropRunningIcon(running.key);
            if (previous == RUNNING) report('Z');
        }
        cancel(&frames);
    } else if (!arm()) {
        session.phase = PAUSED;
        timerError = true;
        report('F');
        bandLog(3, "Minutape: deadline unavailable");
    }
    if (!timerError) feedback();
    show();
}

static Widget *touchArea(void) {
    Widget *w = makeBox(root, NULL);
    if (!w) return NULL;
    clearFlag(w, SCROLLABLE | SCROLL_CHAIN | GESTURE_BUBBLE);
    addFlag(w, CLICKABLE | PRESS_LOCK);
    addEvent(w, lost, PRESS_LOST, NULL);
    return w;
}

static int pageError(void) {
    root = NULL;
    report('E');
    bandLog(3, "Minutape: screen creation failed");
    return -1;
}

static int openPage(void *page, Widget *parent, void *data) {
    (void)page; (void)data;
    root = makeBox(parent, NULL);
    if (!root) return pageError();
    resize(root, WIDTH, HEIGHT);
    background(root, 0, 0);
    opacity(root, 255, 0);
    clearFlag(root, SCROLLABLE);
    padLeft(root, 0, 0);
    padRight(root, 0, 0);
    padTop(root, 0, 0);
    padBottom(root, 0, 0);
    layoutValid = false;
    ruler = touchArea();
    if (!ruler) return pageError();
    resize(ruler, WIDTH - 2 * EDGE, TAPE_BOTTOM - TAPE_TOP);
    alignWidget(ruler, TOP_LEFT, EDGE, TAPE_TOP);
    addEvent(ruler, tapeTouch, PRESSED, (void *)(uintptr_t)PRESSED);
    addEvent(ruler, tapeTouch, PRESSING, (void *)(uintptr_t)PRESSING);
    addEvent(ruler, tapeTouch, RELEASED, (void *)(uintptr_t)RELEASED);
    for (int i = 0; i < BUTTONS; ++i) {
        Widget *w = touchArea();
        if (!w) return pageError();
        addEvent(w, touched, PRESSED, (void *)(uintptr_t)i);
        addEvent(w, released, RELEASED, (void *)(uintptr_t)i);
        widgets[i] = w;
    }
    image = makeImage(root, NULL);
    if (!image) return pageError();
    clearFlag(image, CLICKABLE | SCROLLABLE);
    alignWidget(image, TOP_LEFT, 0, 0);
    show();
    if (!initialized) report('O');
    return 0;
}

static int resumePage(void *page, Widget *parent, void *data) {
    (void)page; (void)parent; (void)data;
    if (root) show();
    return 0;
}

static int leavePage(void *page, Widget *parent, void *data) {
    (void)page; (void)parent; (void)data;
    visible = false;
    held = BUTTONS;
    session.dragging = false;
    cancel(&frames);
    return 0;
}

static int closePage(void *page, Widget *parent, void *data) {
    root = NULL;
    return leavePage(page, parent, data);
}

static const char *title(void) { return "Minutape"; }

static void configureApp(Application *app, Page *page) {
    app->package = "dev.freeband.minutape";
    app->icon = running.icon;
    app->title = title;
    page->create = openPage;
    page->resume = resumePage;
    page->pause = leavePage;
    page->destroy = closePage;
}
