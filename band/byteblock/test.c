#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "snow.h"

static void checkScreen(Countdown *clock, uint32_t now) {
    static Display display;
    draw(&display, clock, now, false);
    if (clock->phase == RUNNING || clock->phase == OVERTIME) {
        assert(!display.cells[SECONDARY].w && display.cells[PRIMARY].w == 112);
    }
    if (clock->phase != SETUP) {
        for (int y = 0; y < 30; ++y)
            for (int x = 0; x < COLS; ++x) assert(display.pixels[y][x] == 0);
        bool label = false;
        for (int y = 30; y < 47; ++y)
            for (int x = 0; x < COLS; ++x) label |= display.pixels[y][x] == 5;
        assert(label && display.pixels[64][COLS/2] == 5);
    }
    for (int i = 0; i < BUTTONS; ++i) {
        Cell a = display.cells[i];
        if (!a.w) continue;
        assert(a.x >= 0 && a.y >= 0 && a.w > 0 && a.h > 0);
        assert(a.x + a.w <= WIDTH && a.y + a.h <= HEIGHT);
        assert(a.w >= 56 && a.h >= 56);
        bool visible = false;
        for (int y = a.y/SCALE; y < (a.y+a.h)/SCALE; ++y) {
            for (int x = a.x/SCALE; x < (a.x+a.w)/SCALE; ++x)
                if (display.pixels[y][x] != display.pixels[y][a.x/SCALE]) visible = true;
        }
        assert(visible);
        for (int j = i + 1; j < BUTTONS; ++j) {
            Cell b = display.cells[j];
            if (b.w) assert(a.x + a.w <= b.x || b.x + b.w <= a.x ||
                            a.y + a.h <= b.y || b.y + b.h <= a.y);
        }
    }
}

static void checkSnow(int minutes) {
    Display d = { 0 };
    Snow pile = { 0 };
    Countdown c = { .duration = minutes * MINUTE };
    press(&c, PRIMARY, 0);
    for (int step = 0; step <= 4; ++step) {
        uint32_t elapsed = c.duration * step / 4;
        snowfall(&d, &pile, &c, elapsed);
        int white = 0;
        for (int x = 0; x < COLS; ++x) {
            bool landed = false;
            for (int y = 0; y < ROWS; ++y) {
                int ink = d.pixels[y][x];
                assert(ink == 0 || ink == 4 || ink == 5);
                if (ink == 5) { landed = true; ++white; }
                else assert(!landed);
            }
        }
        int area = pile.block * pile.block;
        assert(white == (COLS * ROWS / area * step / 4) * area);
    }
}

static void rulerGesture(Countdown *c, int start, int end, int expected) {
    beginTape(c, start, 220, 0);
    slide(c, end, 220, 60);
    releaseTape(c, 90);
    assert(c->phase == SETUP && !c->dragging && c->left == (uint32_t)expected * MINUTE);
}

static void checkOvertimePulses(void) {
    Countdown clock = INITIAL_TIMER;
    press(&clock, PRIMARY, 0);
    assert(!takeOvertimePulse(&clock, 5 * MINUTE));
    assert(expire(&clock, 25 * MINUTE));
    assert(!takeOvertimePulse(&clock, 25 * MINUTE));
    assert(!takeOvertimePulse(&clock, 30 * MINUTE - 1));
    assert(takeOvertimePulse(&clock, 30 * MINUTE));
    assert(!takeOvertimePulse(&clock, 30 * MINUTE));
    assert(takeOvertimePulse(&clock, 35 * MINUTE + 1234));
    assert(takeOvertimePulse(&clock, 40 * MINUTE));
    assert(takeOvertimePulse(&clock, 52 * MINUTE));
    assert(!takeOvertimePulse(&clock, 52 * MINUTE + 1));
    assert(!takeOvertimePulse(&clock, 55 * MINUTE - 1));
    assert(takeOvertimePulse(&clock, 55 * MINUTE));
    press(&clock, PRIMARY, 56 * MINUTE);
    assert(!takeOvertimePulse(&clock, 60 * MINUTE));

    uint32_t end = UINT32_MAX - MINUTE;
    press(&clock, PRIMARY, end - clock.duration);
    assert(deadlineFired(&clock));
    assert(!takeOvertimePulse(&clock, end + 5 * MINUTE - 1));
    assert(takeOvertimePulse(&clock, end + 5 * MINUTE));
}

int main(void) {
    checkOvertimePulses();
    Countdown fine = INITIAL_TIMER;
    beginTape(&fine, 180, 220, UINT32_MAX - 50);
    assert(!slide(&fine, 181, 221, 100));
    assert(slide(&fine, 182, 221, 180) && fine.engaged);
    assert(!slide(&fine, 182, 220, 250));
    assert(!releaseTape(&fine, 300) && fine.duration == 25 * MINUTE);
    beginTape(&fine, 180, 220, 330);
    assert(!slide(&fine, 183, 184, 380));
    assert(!releaseTape(&fine, 400) && fine.duration == 25 * MINUTE);
    beginTape(&fine, 180, 220, 500);
    assert(slide(&fine, 180, 220, 720));
    assert(!slide(&fine, 174, 230, 900));
    assert(fine.position == 25 * MINUTE_PX + 6 && selectedMinutes(&fine) == 25);
    assert(slide(&fine, 170, 240, 920) && selectedMinutes(&fine) == 26);
    assert(!slide(&fine, 173, 240, 995) && selectedMinutes(&fine) == 26);
    assert(slide(&fine, 175, 240, 1000) && selectedMinutes(&fine) == 25);
    assert(!slide(&fine, 148, 240, 1010) && selectedMinutes(&fine) == 27);
    assert(slide(&fine, 132, 240, 1060) && selectedMinutes(&fine) == 28);
    assert(!releaseTape(&fine, 1110) && fine.duration == 28 * MINUTE);
    Countdown c = INITIAL_TIMER;
    Countdown taps = INITIAL_TIMER;
    rulerGesture(&taps, 32, 32, 20);
    rulerGesture(&taps, 120, 120, 19);
    rulerGesture(&taps, 192, 192, 20);
    rulerGesture(&taps, 288, 288, 25);
    rulerGesture(&taps, 160, 144, 26);
    rulerGesture(&taps, 32, 288, 10);
    rulerGesture(&taps, 32, 288, 1);
    rulerGesture(&taps, 32, 32, 1);
    beginTape(&taps, 64, 220, 0);
    slide(&taps, 24, 220, 20);
    slide(&taps, 64, 220, 60);
    releaseTape(&taps, 80);
    assert(taps.left == MINUTE);
    beginTape(&taps, 64, 220, 100);
    assert(!slide(&taps, 260, 220, 180));
    assert(slide(&taps, 244, 220, 250) && selectedMinutes(&taps) == 2);
    beginTape(&c, 240, 220, 0);
    slide(&c, 160, 220, 100);
    assert(selectedMinutes(&c) == 30);
    slide(&c, 272, 220, 200);
    settle(&c);
    assert(c.phase == SETUP && c.left == 23 * MINUTE);
    beginTape(&c, 80, 220, 0);
    slide(&c, 96, 220, 100);
    press(&c, PRIMARY, 0);
    assert(c.phase == SETUP && c.left == 22 * MINUTE);
    assert(countdownColumn(1200000) == 600);
    assert(countdownColumn(1198001) == 600);
    assert(countdownColumn(1198000) == 599);
    assert(countdownColumn(1170000) == 585);
    assert(countdownColumn(1) == 1 && countdownColumn(0) == 0);
    for (int i = 0; i < 2; ++i) {
        beginTape(&c, EDGE, 220, 0);
        slide(&c, WIDTH - EDGE, 220, 400);
        settle(&c);
    }
    assert(c.left == MINUTE);
    checkScreen(&c, 0);
    Countdown background = c;
    press(&background, PRIMARY, 1000);
    assert(remaining(&background, 60999) == 1 && !expire(&background, 60999));
    assert(deadlineFired(&background) && background.phase == OVERTIME && !background.left);
    const int timerAlert = 1, otherAlert = 2;
    assert(finishTap(&background, &timerAlert, &timerAlert, &timerAlert) == OPEN_TAPE);
    assert(finishTap(&background, &timerAlert, &timerAlert, &otherAlert) == DISMISS_ONLY);
    assert(finishTap(&background, &timerAlert, &otherAlert, &timerAlert) == IGNORE_TAP);
    assert(finishTap(&background, &timerAlert, NULL, NULL) == IGNORE_TAP);
    assert(finishCode(true, UINT32_MAX - 100, 1900, DISPATCHED) == 21);
    assert(finishCode(true, UINT32_MAX - 100, 100, UNUSED) == 12);
    assert(finishCode(true, 61000, 60999, COVERED) == 13);
    assert(finishCode(false, 61000, 85000, REFUSED) == 34);
    assert(overtimeMillis(&background, 60999) == 0);
    assert(nextFrameDelay(&background, 61000) == HALF_MINUTE);
    assert(nextFrameDelay(&background, 90999) == 1);
    assert(nextFrameDelay(&background, 91000) == HALF_MINUTE);
    Display zero, later;
    draw(&zero, &background, 61000, false);
    draw(&later, &background, 90999, false);
    assert(!memcmp(zero.pixels, later.pixels, sizeof zero.pixels));
    draw(&later, &background, 91000, false);
    assert(memcmp(zero.pixels, later.pixels, sizeof zero.pixels));
    assert(!expire(&background, 361000) && !deadlineFired(&background));
    draw(&later, &background, 361000, false);
    assert(later.pixels[26][0] == 0 && later.pixels[64][COLS/2] == 5);
    assert(later.pixels[39][33] == 5 && later.pixels[37][35] == 5 && later.pixels[37][33] == 0);
    press(&background, PRIMARY, 362000);
    assert(background.phase == SETUP && background.left == MINUTE && !nextFrameDelay(&background, 362000));
    assert(finishTap(&background, &timerAlert, &timerAlert, &timerAlert) == DISMISS_ONLY);
    press(&background, PRIMARY, 363000);
    press(&background, PRIMARY, 364000);
    assert(!deadlineFired(&background) && background.phase == PAUSED && background.left == 59000);
    press(&background, SECONDARY, 365000);
    assert(!deadlineFired(&background) && background.phase == SETUP);
    press(&background, PRIMARY, 366000);
    assert(expire(&background, 1026000) && !deadlineFired(&background));
    assert(overtimeMillis(&background, 1026000) == 10 * MINUTE);
    draw(&later, &background, 1026000, false);
    assert(later.pixels[39][27] == 5 && later.pixels[37][29] == 5 && later.pixels[37][27] == 0);
    for (uint32_t i = 0; i <= 30; ++i) {
        checkScreen(&background, 426000 + i * HALF_MINUTE);
        checkScreen(&background, 426000 + 1000 * MINUTE + i * HALF_MINUTE);
    }
    Countdown wrapped = c;
    press(&wrapped, PRIMARY, UINT32_MAX - 30000);
    assert(expire(&wrapped, 59999) && overtimeMillis(&wrapped, 59999) == HALF_MINUTE);
    uint32_t start = UINT32_MAX - 200;
    press(&c, PRIMARY, start);
    beginTape(&c, 80, 220, start + 405);
    slide(&c, 160, 220, start + 500);
    assert(!c.dragging);
    assert(remaining(&c, start + 1200) == 58800);
    press(&c, PRIMARY, start + 1234);
    assert(c.phase == PAUSED && remaining(&c, 200000) == 58766);
    checkScreen(&c, 200000);
    press(&c, PRIMARY, 200000);
    assert(!expire(&c, 258765));
    assert(expire(&c, 258766));
    assert(!expire(&c, 300000) && c.phase == OVERTIME && overtimeMillis(&c, 300000) == 41234);
    checkScreen(&c, 300000);
    press(&c, PRIMARY, 300000);
    assert(c.phase == SETUP);
    press(&c, PRIMARY, 300000);
    assert(remaining(&c, 300001) == 59999);
    press(&c, PRIMARY, 300002);
    press(&c, SECONDARY, 300002);
    assert(c.phase == SETUP && c.left == MINUTE && !expire(&c, 400000));
    press(&c, PRIMARY, 400000);
    assert(press(&c, PRIMARY, 460001) && c.phase == OVERTIME);
    press(&c, PRIMARY, 460010);
    for (int i = 0; i < 55; ++i) {
        beginTape(&c, WIDTH - EDGE, 220, 0);
        slide(&c, EDGE, 220, 400);
        settle(&c);
    }
    assert(c.left == MAX_MINUTES * MINUTE);
    press(&c, PRIMARY, 0);
    for (uint32_t t = 0; t < c.duration; t += COLUMN_MS) checkScreen(&c, t);
    Countdown sample = { .duration = 99 * MINUTE };
    press(&sample, PRIMARY, 0);
    for (uint32_t t = 0; t < sample.duration; t += COLUMN_MS) checkScreen(&sample, t);
    checkSnow(1);
    checkSnow(10);
    checkSnow(25);
    checkSnow(MAX_MINUTES);
    assert(expire(&c, c.duration + 8000));
    assert(!expire(&c, c.duration + 9000));
    puts("Timer: hold, drag, haptic steps, tape, controls, rollover, single alert, overtime ticks and desktop snow passed");
}
