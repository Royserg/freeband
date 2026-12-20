// MiWatchNativeApps ABI subset, M2552B1 Global 3.201.026 only. See docs/BYTEBLOCK.md.
// Copyright (c) 2026 m0tral, MIT (see LICENSE.miwatch).
#ifndef BYTEBLOCK_GLOBAL_H
#define BYTEBLOCK_GLOBAL_H

#include <stddef.h>
#include <stdint.h>

typedef struct Widget Widget;
typedef struct Event Event;
typedef struct Timer Timer;
typedef struct { int32_t x, y; } Point;
typedef struct { uint32_t words[3]; } Vibration;
typedef struct { uint64_t words[11]; } LoopTimer;
typedef void (*Timeout)(LoopTimer *);
_Static_assert(sizeof(LoopTimer) == 88 && _Alignof(LoopTimer) == 8, "libuv timer ABI");
typedef void (*Tick)(Timer *);
typedef void (*Click)(Event *);
typedef struct {
    uint32_t key, priority;
    const char *icon;
    Click tap;
    void (*draw)(void *, Widget *, const char *);
    uint32_t reserved[2];
    Widget *widget;
} RunningIcon;
_Static_assert(sizeof(RunningIcon) == 32 && offsetof(RunningIcon, widget) == 28, "running icon ABI");
typedef struct {
    uint8_t magic, format;
    uint16_t flags, width, height, stride, reserved;
    uint32_t bytes;
    const void *pixels, *extra;
} Image;
_Static_assert(sizeof(Image) == 24 && offsetof(Image, pixels) == 16, "LVGL image ABI");
typedef int (*Lifecycle)(void *, Widget *, void *);

typedef struct {
    uint32_t reserved[2];
    const char *package, *icon;
    uint16_t id, flags;
    uint32_t fields[2];
    const char *(*title)(void);
    uint32_t tail[8];
} Application;

typedef struct {
    uint32_t header[4];
    const char *name;
    uint16_t id, app;
    uint8_t fields[17], layer, runtime[34];
    Lifecycle create, resume, newData, start, pause, stop, destroy;
    uint32_t tail[3];
} Page;

typedef struct { uint32_t words[46]; } Reminder;
typedef void (*ReminderCreate)(Reminder *, Widget *, uint32_t);
typedef struct {
    uint32_t reserved;
    uint16_t page, app;
    uint32_t options[9];
} Navigation;
_Static_assert(sizeof(Navigation) == 44 && offsetof(Navigation, page) == 4 &&
               offsetof(Navigation, app) == 6, "reminder navigation ABI");
_Static_assert(sizeof(Application) == 64 && offsetof(Application, title) == 28, "application layout");
_Static_assert(sizeof(Page) == 116 && offsetof(Page, create) == 76 && offsetof(Page, layer) == 41, "page layout");
_Static_assert(sizeof(Reminder) == 184, "reminder layout");

typedef void (*Install)(Application *, Page **, int);
#define installPage (*(Install const *)0x200B72E0u)
#define API(address, result, ...) ((result (*)(__VA_ARGS__))((address) | 1u))
#define lookupApp        API(0x2C7AB19C, const Application *, uint16_t)
#define showInLauncher   API(0x2C48C3E4, void, uint16_t)
#define bandLog          API(0x2C1BEAB8, int, int, const char *, ...)
#define uiLoop           (*(void *const *)0x200E8AE0u)
#define loopTimerInit    API(0x2C29FD10, int, void *, LoopTimer *)
#define loopTimerStart   API(0x2C29FF00, int, LoopTimer *, Timeout, uint64_t, uint64_t)
#define loopTimerStop    API(0x2C29FD58, int, LoopTimer *)
#define updateLoopTime   API(0x2C298B4C, void, void *)
#define elapsedMillis    API(0x2C7E483C, uint64_t, void)
#define addRunningIcon   API(0x2C44E040, void, const RunningIcon *)
#define dropRunningIcon  API(0x2C44E068, void, uint32_t)
#define openRunningApp   API(0x0C44DF84, void, Event *)
#define drawRunningIcon  API(0x0C44DF58, void, void *, Widget *, const char *)
#define activeInput      API(0x2C557CF0, void *, void)
#define inputPoint       API(0x2C5583C0, void, void *, Point *)
#define vibrate          API(0x2C7E1D8C, int, const Vibration *)
#define makeTimer        API(0x2C558208, Timer *, Tick, uint32_t, void *)
#define dropTimer        API(0x2C558330, void, Timer *)
#define makeBox          API(0x2C558560, Widget *, Widget *, void *)
#define makeImage        API(0x2C5587A0, Widget *, Widget *, void *)
#define makeLabel        API(0x2C559B28, Widget *, Widget *)
#define labelText        API(0x2C558FC0, void, Widget *, const char *)
#define imageSource      API(0x2C557DD0, void, Widget *, const void *)
#define background       API(0x2C5594B8, void, Widget *, uint32_t, uint32_t)
#define opacity          API(0x2C5594A0, void, Widget *, uint8_t, uint32_t)
#define resize           API(0x2C558EE0, void, Widget *, int, int)
#define alignWidget      API(0x2C5593B0, void, Widget *, int, int, int)
#define addFlag          API(0x2C557C98, void, Widget *, uint32_t)
#define clearFlag        API(0x2C559B38, void, Widget *, uint32_t)
#define padLeft          API(0x2C558750, void, Widget *, int, uint32_t)
#define padTop           API(0x2C557C40, void, Widget *, int, uint32_t)
#define padRight         API(0x2C5591C8, void, Widget *, int, uint32_t)
#define padBottom        API(0x2C559470, void, Widget *, int, uint32_t)
#define addEvent         API(0x2C557DF0, void, Widget *, Click, uint8_t, void *)
#define eventData        API(0x2C558070, void *, Event *)
#define reminderID       API(0x2C7DB0EC, void, Reminder *, uint32_t)
#define reminderLevel    API(0x2C7DB0CC, void, Reminder *, uint8_t)
#define reminderKind     API(0x2C7DB0FC, void, Reminder *, uint8_t)
#define reminderVibrate  API(0x2C7DB0DC, void, Reminder *, uint8_t, uint8_t)
#define reminderInQuiet  API(0x2C7DA63C, void, Reminder *, uint8_t)
#define reminderInSleep  API(0x2C7DA654, void, Reminder *, uint8_t)
#define reminderInMute   API(0x2C7DA66C, void, Reminder *, uint8_t)
#define reminderOffWrist API(0x2C7DA684, void, Reminder *, uint8_t)
#define reminderLife     API(0x2C7DA61C, void, Reminder *, int32_t)
#define reminderScreen   API(0x2C7DA62C, void, Reminder *, int32_t)
#define reminderCreate   API(0x2C7DA594, void, Reminder *, ReminderCreate)
#define reminderStart    API(0x2C7DA6CC, int, Reminder *)
#define reminderCancel   API(0x2C7DB0B0, void, uint32_t)
#define activeReminders  ((const void *)0x200B7574u)
#define frontReminder()  (API(0x2C5583F8, Reminder *, const void *)(activeReminders))
#define firstReminder()  (API(0x2C558F00, Reminder *, const void *)(activeReminders))
#define reminderNavigate API(0x2C7DB3F8, void, uint32_t, Navigation *)
#define prepareAlarm     API(0x2C45041C, void, void)
#define alarmPending     API(0x2C54EA88, uint8_t, void)
#define setAlarmPending  API(0x2C54EA74, void, uint8_t)

enum {
    HIDDEN = 1, CLICKABLE = 2, SCROLLABLE = 16, SCROLL_CHAIN = 3 << 8,
    PRESS_LOCK = 1 << 13, GESTURE_BUBBLE = 1 << 15,
    TOP_LEFT = 1, CENTER = 9, PRESSED = 1, PRESSING = 2, PRESS_LOST = 3, CLICKED = 7, RELEASED = 8
};

#endif
