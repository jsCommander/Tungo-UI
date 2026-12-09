#ifndef TUNGO_LINUX_TRAY_H
#define TUNGO_LINUX_TRAY_H
#include <stdint.h>

typedef struct TungoTray TungoTray;
/* A 32x32 RGBA icon. This object and all calls belong to the UI thread. */
TungoTray *tungo_tray_open(const uint8_t *rgba);
void tungo_tray_set_icon(TungoTray *, const uint8_t *rgba);
void tungo_tray_update(TungoTray *, const char *tooltip, const char *action, int enabled);
/* Returns one menu action (0=open, 1=toggle, 2=exit), or -1. */
int tungo_tray_poll(TungoTray *, int *available);
void tungo_tray_close(TungoTray *);
/* X11/XWayland only. Other display servers keep their normal minimize path. */
int tungo_tray_window_visible(uint64_t display, uint64_t window, int visible);
#endif
