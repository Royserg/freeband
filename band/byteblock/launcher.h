// Global 3.201.026 only. See docs/BYTEBLOCK.md.
#ifndef FREEBAND_LAUNCHER_H
#define FREEBAND_LAUNCHER_H
#include "global_3_201_026.h"
#include <stdbool.h>

enum { BYTEBLOCK_ID = 0xD6, APP_ID = 0xD7 };
static void configureApp(Application *app, Page *page);

typedef struct {
    uint16_t id, reserved;
    uint32_t fields[4], flags;
} LauncherItem;
_Static_assert(offsetof(LauncherItem, flags) == 20, "launcher flags");
#define launcherItems ((const void *)0x200A1EECu)
#define listHead      API(0x2C558F00, const LauncherItem *, const void *)
#define listNext      API(0x2C559358, const LauncherItem *, const void *, const LauncherItem *)
#define fileOpen      API(0x2C1B9364, void *, const char *, const char *)
#define fileWrite     API(0x2C1B9AD4, size_t, const void *, size_t, size_t, void *)
#define fileClose     API(0x2C1B9438, int, void *)

static char record[] = INSTALL_BUILD "P?";
enum { REPORT_BYTES = sizeof record - 1 };
_Static_assert(REPORT_BYTES == 4, "installer status format");

static void report(char stage) {
    record[2] = stage;
    void *file = fileOpen("/tmp/freeband_byteblock_attempt", "r+b");
    if (file) {
        size_t n = fileWrite(record, 1, REPORT_BYTES, file);
        if (fileClose(file) == 0 && n == REPORT_BYTES) return;
    }
    bandLog(3, "Freeband " INSTALL_BUILD ": cannot record %c", stage);
}

static char launcherState(void) {
    const LauncherItem *item = listHead(launcherItems);
    for (unsigned i = 0; item && i < 128; ++i) {
        if (item->id == APP_ID) return (item->flags & 1) ? 'H' : 'V';
        item = listNext(launcherItems, item);
    }
    return item ? 'U' : 'M';
}

static void registerApp(Timer *timer) {
    dropTimer(timer);
    report('C');
    record[3] = lookupApp(BYTEBLOCK_ID) ? 'Y' : 'N';
    if (lookupApp(APP_ID)) {
        report('D');
        return;
    }
    static Application app = { .id = APP_ID };
    static Page page = { .app = APP_ID, .layer = 1 };
    static Page *pages[1];
    page.name = "main";
    configureApp(&app, &page);
    pages[0] = &page;
    report('R');
    installPage(&app, pages, 1);
    report('A');
    showInLauncher(APP_ID);
    report('L');
    if (!lookupApp(APP_ID)) {
        report('N');
        return;
    }
    report('B');
    report(launcherState());
}

__attribute__((constructor)) int module_initialize(void) {
    static bool started;
    if (started) return 0;
    started = true;
    report('I');
    if (!makeTimer(registerApp, 500, NULL)) {
        report('F');
        return -1;
    }
    report('T');
    return 0;
}

#endif
