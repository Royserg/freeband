#ifndef BYTEBLOCK_TIMER_H
#define BYTEBLOCK_TIMER_H

#include <stdbool.h>
#include <stdint.h>

enum Phase { SETUP, RUNNING, PAUSED, OVERTIME };
enum Action { PRIMARY, SECONDARY, BUTTONS };
enum { MINUTE = 60000, MAX_MINUTES = 999, MINUTE_PX = 16, HOLD_MS = 220, HAPTIC_MS = 55 };
enum { COLUMN_MS = 2000, COLUMNS_PER_MINUTE = MINUTE / COLUMN_MS, HALF_MINUTE = MINUTE / 2 };
enum { OVERTIME_PULSE_MS = 5 * MINUTE };
enum { TAPE_TOP = 88, TAPE_BOTTOM = 328, TAPE_WIDTH = 336, EDGE = 16 };

typedef struct {
    enum Phase phase;
    uint32_t duration, left, anchor, nextPulse;
    uint32_t pressedAt, lastTick;
    bool dragging, engaged;
    int originX, originY, position, selected;
} Countdown;

#define INITIAL_TIMER { .duration = 25 * MINUTE, .left = 25 * MINUTE }

enum AlertResult { DISPATCHED = 1, UNUSED, COVERED, REFUSED, NOT_CREATED };
enum AlertTap { IGNORE_TAP, DISMISS_ONLY, OPEN_TAPE };

static inline enum AlertTap finishTap(const Countdown *clock, const void *tapped,
                                      const void *front, const void *first) {
    if (!tapped || tapped != front) return IGNORE_TAP;
    // Native navigation clears the entire active reminder list.
    return clock->phase == OVERTIME && tapped == first ? OPEN_TAPE : DISMISS_ONLY;
}

static inline uint8_t finishCode(bool fromDeadline, uint32_t due, uint32_t now, enum AlertResult result) {
    int source = !fromDeadline ? 30 : (int32_t)(now - due) > 2000 ? 20 : 10;
    return source + result;
}

static inline int selectedMinutes(const Countdown *clock) {
    return clock->dragging ? clock->selected : (int)(clock->duration / MINUTE);
}

static inline void beginTape(Countdown *clock, int x, int y, uint32_t now) {
    if (clock->phase != SETUP) return;
    clock->originX = x;
    clock->originY = y;
    clock->pressedAt = now;
    clock->lastTick = now - HAPTIC_MS;
    clock->engaged = false;
    clock->selected = (int)(clock->duration / MINUTE);
    clock->position = clock->selected * MINUTE_PX;
    clock->dragging = true;
}

static inline int clamp(int value, int low, int high) {
    return value < low ? low : value > high ? high : value;
}

static inline bool slide(Countdown *clock, int x, int y, uint32_t now) {
    if (!clock->dragging) return false;
    int delta = clock->originX - x;
    if (!clock->engaged) {
        int dy = y - clock->originY;
        int vertical = dy < 0 ? -dy : dy;
        if (vertical > 12 && vertical > (delta < 0 ? -delta : delta)) {
            clock->dragging = false;
            return false;
        }
        if (delta > -6 && delta < 6) {
            if (now - clock->pressedAt < HOLD_MS) return false;
            clock->engaged = true;
            clock->originX = x;
            clock->lastTick = now;
            return true;
        }
        clock->engaged = true;
    }
    // Discard overshoot at the limits so reversing the drag works immediately.
    clock->originX = x;
    clock->position = clamp(clock->position + delta, MINUTE_PX, MAX_MINUTES * MINUTE_PX);
    // Two pixels of hysteresis keep a finger on a half-tick from buzzing back and forth.
    int distance = clock->position - clock->selected * MINUTE_PX;
    if (distance > -MINUTE_PX/2-2 && distance < MINUTE_PX/2+2) return false;
    clock->selected = (clock->position + MINUTE_PX/2) / MINUTE_PX;
    if (now - clock->lastTick < HAPTIC_MS) return false;
    clock->lastTick = now;
    return true;
}

static inline void settle(Countdown *clock) {
    if (!clock->dragging) return;
    clock->duration = clock->left = selectedMinutes(clock) * MINUTE;
    clock->dragging = false;
}

static inline bool releaseTape(Countdown *clock, uint32_t now) {
    if (!clock->dragging) return false;
    int previous = clock->selected;
    if (!clock->engaged && now - clock->pressedAt < HOLD_MS) {
        int x = clock->originX;
        int offset = x < TAPE_WIDTH/4 ? -5 : x < TAPE_WIDTH/2 ? -1 : x < TAPE_WIDTH*3/4 ? 1 : 5;
        clock->selected = clamp(previous + offset, 1, MAX_MINUTES);
    }
    settle(clock);
    return previous != clock->selected;
}

static inline int countdownColumn(uint32_t left) {
    return (int)((left + COLUMN_MS - 1) / COLUMN_MS);
}

static inline uint32_t remaining(const Countdown *clock, uint32_t now) {
    if (clock->phase != RUNNING) return clock->left;
    uint32_t elapsed = now - clock->anchor;
    return elapsed < clock->left ? clock->left - elapsed : 0;
}

static inline uint32_t overtimeMillis(const Countdown *clock, uint32_t now) {
    // An early one-shot can lead the display clock by part of a tick.
    int32_t elapsed = (int32_t)(now - clock->anchor);
    return elapsed > 0 ? (uint32_t)elapsed : 0;
}

static inline bool takeOvertimePulse(Countdown *clock, uint32_t now) {
    if (clock->phase != OVERTIME || (int32_t)(now - clock->nextPulse) < 0) return false;
    // Skip missed marks without drifting from the original end time.
    uint32_t late = now - clock->nextPulse;
    clock->nextPulse = now + OVERTIME_PULSE_MS - late % OVERTIME_PULSE_MS;
    return true;
}

static inline uint32_t nextFrameDelay(const Countdown *clock, uint32_t now) {
    if (clock->phase == OVERTIME)
        return HALF_MINUTE - overtimeMillis(clock, now) % HALF_MINUTE;
    if (clock->phase != RUNNING) return 0;
    uint32_t left = remaining(clock, now);
    return left > COLUMN_MS ? (left - 1) % COLUMN_MS + 1 : 0;
}

// The scheduled end, not the first repaint, is the origin of overtime.
static inline bool deadlineFired(Countdown *clock) {
    if (clock->phase != RUNNING) return false;
    clock->anchor += clock->left;
    clock->nextPulse = clock->anchor + OVERTIME_PULSE_MS;
    clock->phase = OVERTIME;
    clock->left = 0;
    return true;
}

static inline bool expire(Countdown *clock, uint32_t now) {
    return remaining(clock, now) == 0 && deadlineFired(clock);
}

static inline bool press(Countdown *clock, enum Action action, uint32_t now) {
    if (expire(clock, now)) return true;
    if (clock->dragging) {
        settle(clock);
        return false;
    }
    if (clock->phase == OVERTIME) {
        if (action == PRIMARY) {
            clock->phase = SETUP;
            clock->left = clock->duration;
        }
        return false;
    }
    if (action == PRIMARY) {
        if (clock->phase == RUNNING) {
            clock->left = remaining(clock, now);
            clock->phase = PAUSED;
        } else {
            if (clock->phase != PAUSED) clock->left = clock->duration;
            clock->anchor = now;
            clock->phase = RUNNING;
        }
    } else if (action == SECONDARY && clock->phase == PAUSED) {
        clock->phase = SETUP;
        clock->left = clock->duration;
    }
    return false;
}

#endif
