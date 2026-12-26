#include <X11/Xlib.h>
#include <X11/keysym.h>
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// Synthetic game for a private Xvfb display. It starts from the Deck save
// and changes the save only on SIGTERM from the production supervisor.
static volatile sig_atomic_t stopping;
static void stop(int unused) {
  (void)unused;
  stopping = 1;
}

int main(int argc, char **argv) {
  if (argc != 2 || chdir(argv[1]) != 0 || getenv("HOST_SECRET") ||
      getenv("HOST_AGENT_KEY") || getenv("SELKIES_MASTER_TOKEN")) return 2;
  umask(0077);
  FILE *save = fopen("Saves/slot01.dat", "rb");
  char bytes[18006];
  if (!save || fread(bytes, 1, sizeof bytes, save) != 18005 ||
      memcmp(bytes, "deck\n", 5) != 0) return 3;
  fclose(save);
  signal(SIGTERM, stop);
  FILE *pid = fopen("pid", "wx"), *ticks = fopen("ticks", "wx");
  FILE *events = fopen("events", "wx");
  if (!pid || !ticks || !events) return 4;
  fprintf(pid, "%ld", (long)getpid());
  fclose(pid);
  Display *display = XOpenDisplay(NULL);
  if (!display) return 1;
  Window root = DefaultRootWindow(display);
  Window window = XCreateSimpleWindow(display, root, 0, 0, 1280, 800, 0, 0, 0x223747);
  XSelectInput(display, window, ButtonPressMask | ButtonReleaseMask | KeyPressMask | KeyReleaseMask);
  XMapRaised(display, window);
  XSetInputFocus(display, window, RevertToPointerRoot, CurrentTime);
  GC gc = XCreateGC(display, window, 0, NULL);
  int clicks = 0, presses = 0;
  for (int frame=0; !stopping; ++frame) {
    while (XPending(display)) {
      XEvent event;
      XNextEvent(display, &event);
      if (event.type == ButtonPress && event.xbutton.button == 1) {
        clicks++; fputs("pointer-press\n", events);
      }
      if (event.type == ButtonRelease && event.xbutton.button == 1) fputs("pointer-release\n", events);
      if (event.type == KeyPress && XLookupKeysym(&event.xkey,0) == XK_space) {
        presses++; fputs("space-press\n", events);
      }
      if (event.type == KeyRelease && XLookupKeysym(&event.xkey,0) == XK_space) fputs("space-release\n", events);
      fflush(events);
    }
    XSetForeground(display, gc, 0x223747);
    XFillRectangle(display, window, gc, 0, 0, 1280, 800);
    XSetForeground(display, gc, 0x83c4ec);
    XFillRectangle(display, window, gc, 80, 300, 1120, 200);
    XSetForeground(display, gc, clicks % 2 ? 0xf05946 : 0x34c8d9);
    XFillRectangle(display, window, gc, 120, 325, 130, 125);
    XSetForeground(display, gc, presses % 2 ? 0xf05946 : 0x34c8d9);
    XFillRectangle(display, window, gc, 1025, 325, 130, 125);
    XSetForeground(display, gc, 0x0e273e);
    char title[100];
    int len = snprintf(title, sizeof(title), "VNVault live test    frame %d    pointer %d    Space %d", frame, clicks, presses);
    XDrawString(display, window, gc, 420, 408, title, len);
    XSetForeground(display, gc, 0x37b398);
    XFillRectangle(display, window, gc, 80 + (frame * 9) % 1050, 510, 70, 6);
    XFlush(display);
    fputc(1, ticks);
    fflush(ticks);
    usleep(33333);
  }
  fclose(ticks);
  fclose(events);
  XCloseDisplay(display);
  save = fopen("final", "wx");
  if (!save || fwrite("linux\n", 1, 6, save) != 6 ||
      fwrite(bytes + 5, 1, 18000, save) != 18000 ||
      fclose(save) || rename("final", "Saves/slot01.dat")) return 5;
  return 0;
}
