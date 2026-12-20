#ifndef BYTEBLOCK_SNOW_H
#define BYTEBLOCK_SNOW_H

#include "display.h"

enum { SNOW_COLS = 28, SNOW_ROWS = 40, SNOW_CAPACITY = SNOW_COLS * SNOW_ROWS };

typedef struct {
    uint32_t seed, duration;
    int columns, rows, block;
    uint8_t order[SNOW_CAPACITY];
} Snow;

static uint32_t nextFlake(uint32_t *state) {
    *state = *state * 1664525u + 1013904223u;
    return *state >> 8;
}

// Record only the landing column. Its earlier landings determine the row.
static void prepareSnow(Snow *snow, uint32_t duration, uint32_t seed) {
    if (snow->duration == duration && snow->seed == seed) return;
    snow->duration = duration;
    snow->seed = seed;
    int scale = duration >= 900 * SNOW_CAPACITY ? 1 : duration >= 900 * SNOW_CAPACITY / 4 ? 2 : 4;
    snow->columns = SNOW_COLS / scale;
    snow->rows = SNOW_ROWS / scale;
    snow->block = 3 * scale;
    uint32_t rng = snow->seed;
    int columns = snow->columns;
    uint8_t height[SNOW_COLS];
    for (int i = 0; i < columns; ++i) height[i] = 0;
    int wind = nextFlake(&rng) % columns;
    for (int i = 0; i < columns * snow->rows; ++i) {
        if (i % columns == 0) wind = (wind + columns + (int)(nextFlake(&rng) % 3) - 1) % columns;
        int x = nextFlake(&rng) % columns;
        if (nextFlake(&rng) % 4 == 0) x = (x + wind) / 2;
        while (height[x] == snow->rows) x = (x + 1) % columns;
        for (;;) {
            int lower = x;
            if (x && height[x-1] < height[lower]) lower = x-1;
            if (x+1 < columns && height[x+1] < height[lower]) lower = x+1;
            if (height[x] - height[lower] < 2) break;
            x = lower;
        }
        snow->order[i] = x;
        ++height[x];
    }
}

// Split the product so a 999-minute session fits in 32 bits on the band.
static uint32_t landingTime(const Snow *snow, int index) {
    uint32_t count = snow->columns * snow->rows, n = index + 1;
    return (snow->duration / count) * n + ((snow->duration % count) * n + count - 1) / count;
}

static void snowfall(Display *d, Snow *s, const Countdown *clock, uint32_t elapsed) {
    fill(d, 0, 0, COLS, ROWS, 0);
    prepareSnow(s, clock->duration, clock->anchor);
    int block = s->block, count = s->columns * s->rows;
    uint8_t height[SNOW_COLS];
    for (int x = 0; x < s->columns; ++x) height[x] = 0;
    int first = 0, end = count;
    while (first < end) {
        int mid = (first + end) / 2;
        if (landingTime(s, mid) <= elapsed) first = mid + 1;
        else end = mid;
    }
    for (int i = 0; i < first; ++i) ++height[s->order[i]];
    for (int x = 0; x < s->columns; ++x) {
        int h = block * height[x];
        fill(d, x*block, ROWS-h, block, h, 5);
    }
    if (clock->phase != RUNNING) return;
    uint32_t rowTime = 150 * block;
    for (int i = first; i < count; ++i) {
        uint32_t distance = (landingTime(s, i) - elapsed) / rowTime;
        if (distance >= (uint32_t)s->rows) break;
        int x = s->order[i], row = height[x]++ + (int)distance;
        if (row < s->rows) fill(d, x*block, ROWS-(row+1)*block, block, block, 4);
    }
}

#endif
