#ifndef BYTEBLOCK_DISPLAY_H
#define BYTEBLOCK_DISPLAY_H

#include "timer.h"
#include "art.h"

enum { SCALE = 4, COLS = 84, ROWS = 120, WIDTH = COLS * SCALE, HEIGHT = ROWS * SCALE };

typedef struct {
    int16_t x, y, w, h;
} Cell;

typedef struct {
    Cell cells[BUTTONS];
    uint8_t pixels[ROWS][COLS];
} Display;

static void fill(Display *d, int x, int y, int w, int h, uint8_t ink) {
    for (int j = y; j < y + h; ++j)
        for (int i = x; i < x + w; ++i) d->pixels[j][i] = ink;
}

static int labelColumns(int value) {
    int width = 5;
    while (value >= 10) {
        width += 6;
        value /= 10;
    }
    return width;
}

static void number(Display *d, int value, int right, int y, int scale, int ink) {
    int x = right - 5*scale;
    do {
        const uint8_t *glyph = digits[value % 10];
        for (int j = 0; j < 7; ++j)
            for (int i = 0; i < 5; ++i)
                if (glyph[j] & (16 >> i)) fill(d, x+i*scale, y+j*scale, scale, scale, ink);
        x -= 6*scale;
        value /= 10;
    } while (value);
}

static void tape(Display *d, const Countdown *clock, uint32_t now) {
    bool setup = clock->phase == SETUP, overtime = clock->phase == OVERTIME;
    const int divisions = setup || overtime ? 1 : 6;
    const int majorEvery = divisions == 1 ? 5 : divisions;
    int step, position;
    if (setup) {
        step = MINUTE_PX / SCALE;
        position = clock->dragging ? (clock->position + SCALE/2) / SCALE : selectedMinutes(clock) * step;
    } else if (overtime) {
        step = COLUMNS_PER_MINUTE / majorEvery;
        position = -(int)(overtimeMillis(clock, now) / HALF_MINUTE) * (step / 2);
    } else {
        step = COLUMNS_PER_MINUTE / divisions;
        position = countdownColumn(remaining(clock, now));
    }
    int center = (position + (position < 0 ? -step/2 : step/2)) / step;
    int low = COLS, high = 0;
    for (int i = 0; i <= 26; ++i) {
        int mark = center + (i % 2 ? -(i+1)/2 : i/2);
        if (!overtime && (mark < 0 || mark > MAX_MINUTES * divisions)) continue;
        int delta = mark * step - position;
        int k = delta < 0 ? -delta : delta;
        if (k >= (int)(sizeof drum / sizeof drum[0])) continue;
        int x = COLS/2 + (delta < 0 ? -drum[k].dx : drum[k].dx);
        int ink = drum[k].ink;
        bool major = mark % majorEvery == 0;
        if (mark < 0 && ink < 5) ++ink;
        if (!setup && major && k <= COLUMNS_PER_MINUTE/2) ink = 5;
        int h = major ? drum[k].major : drum[k].minor;
        int bottom = 62 - drum[k].lift;
        fill(d, x, bottom-h, 1, h, ink);
        if (!major || !drum[k].size) continue;
        int minute = mark < 0 ? -mark : mark / divisions;
        int columns = labelColumns(minute) + (mark < 0 ? 4 : 0);
        int size = !setup && k <= 10 && columns < COLS/2 - k ? 2 : 1;
        int width = columns * size;
        int start = x - width/2, end = start + width;
        if (start < 1 || end >= COLS || (start < high+2 && end > low-2)) continue;
        int top = bottom-h-2-7*size;
        if (mark < 0) {
            fill(d, start+size, top+2*size, size, 3*size, ink);
            fill(d, start, top+3*size, 3*size, size, ink);
        }
        number(d, minute, end, top, size, ink);
        if (start < low) low = start;
        if (end > high) high = end;
    }
    for (int i = 0; i < (clock->dragging && clock->engaged ? 5 : 3); ++i)
        fill(d, COLS/2-i, 64+i, 2*i+1, 1, 5);
    if (setup) {
        int minutes = selectedMinutes(clock);
        int width = labelColumns(minutes) * 3;
        number(d, minutes, (COLS + width + 1) / 2, 9, 3, 5);
    }
}

static void control(Display *d, enum Action action, enum Phase phase, int x) {
    int y = 86, ink = action == PRIMARY ? 5 : 3;
    d->cells[action] = (Cell){ (x-4)*SCALE, (y-4)*SCALE, 28*SCALE, 28*SCALE };
    for (int j = 0; j < 20; ++j) {
        int edge = j < 10 ? j : 19-j;
        int inset = edge < 2 ? 2-edge : 0;
        fill(d, x+inset, y+j, 20-2*inset, 1, ink);
        if (edge) fill(d, x+inset+1, y+j, 18-2*inset, 1, 0);
    }
    if (phase == OVERTIME) {
        static const int offsets[] = {10,12,10,8,6};
        for (int i = 0; i < 5; ++i) fill(d, x+5+2*i, y+offsets[i], 2, 2, ink);
    } else if (action == SECONDARY) {
        fill(d, x+6, y+6, 8, 8, ink);
    } else if (phase == RUNNING) {
        fill(d, x+6, y+5, 3, 10, ink);
        fill(d, x+11, y+5, 3, 10, ink);
    } else {
        for (int i = 0; i < 3; ++i) fill(d, x+7+2*i, y+5+2*i, 2, 10-4*i, ink);
    }
}

static void draw(Display *d, const Countdown *clock, uint32_t now, bool timerError) {
    for (int i = 0; i < BUTTONS; ++i) d->cells[i] = (Cell){ 0 };
    fill(d, 0, 0, COLS, ROWS, 0);
    enum Phase phase = clock->phase;
    tape(d, clock, now);
    if (phase == PAUSED) {
        control(d, PRIMARY, phase, 15);
        control(d, SECONDARY, phase, 49);
    } else control(d, PRIMARY, phase, 32);
    if (timerError) {
        fill(d, 41, 72, 2, 6, 5);
        fill(d, 41, 80, 2, 2, 5);
    }
}

#endif
