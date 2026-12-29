// SPDX-License-Identifier: GPL-3.0-or-later
// Stands in for the console, so that the program's own logic can run on a Mac or Linux. It proves nothing about a PS5.
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>
#include "../selftest/console.h"

static int fails(const char *name) { const char *f = getenv("FAKE_FAIL"); return f && !strcmp(f, name); }
static uint32_t *buffers[2], last_color;
static int reads, blocks, loud, open_things;

uint32_t kernel_get_fw_version(void) { return 0x13600000; }
int sceKernelGetHwModelName(char *n) { strcpy(n, "FAKE"); return 0; }
int sceKernelAllocateMainDirectMemory(size_t s, size_t a, int t, intptr_t *p) { (void)a; (void)t; *p = (intptr_t)malloc(s); open_things++; return 0; }
int sceKernelMapDirectMemory(void **v, size_t s, int p, int f, intptr_t ph, size_t a) { (void)s; (void)p; (void)f; (void)a; *v = (void *)ph; return 0; }
int sceKernelReleaseDirectMemory(intptr_t p, size_t s) { (void)s; free((void *)p); open_things--; return 0; }
int sceKernelCreateEqueue(EventQueue **q, const char *n) { (void)n; *q = (EventQueue *)&reads; open_things++; return 0; }
int sceKernelWaitEqueue(EventQueue *q, struct kevent *e, int c, int *n, unsigned *t) { (void)q; (void)e; (void)c; (void)t; usleep(2000); *n = !fails("wait"); return fails("wait") ? 0x8002003c : 0; }
int sceKernelDeleteEqueue(EventQueue *q) { (void)q; open_things--; return 0; }
int sceSystemServiceHideSplashScreen(void) { return 0; }
int sceVideoOutOpen(int u, int b, int i, const void *o) { (void)u; (void)b; (void)i; (void)o; if (fails("video")) return (int)0x80290001; open_things++; return 0; }
void sceVideoOutClose(int h) { (void)h; open_things--; printf("[fake] %d things still open, last colour %08x, %d loud blocks\n", open_things, last_color, loud); }
int sceVideoOutAddFlipEvent(EventQueue *q, int h, void *d) { (void)q; (void)h; (void)d; return 0; }
int sceVideoOutDeleteFlipEvent(EventQueue *q, int h) { (void)q; (void)h; return 0; }
int sceVideoOutSetFlipRate(int h, int r) { (void)h; (void)r; return 0; }
void sceVideoOutSetBufferAttribute2(VideoAttribute *a, uint64_t f, uint32_t t, uint32_t w, uint32_t h, uint64_t o, uint32_t c, uint64_t d) { (void)a; (void)f; (void)t; (void)w; (void)h; (void)o; (void)c; (void)d; }
int sceVideoOutRegisterBuffers2(int h, int s, int f, VideoBuffer *b, int n, VideoAttribute *a, int c, void *o) { (void)h; (void)s; (void)f; (void)a; (void)c; (void)o; for (int i = 0; i < n; i++) buffers[i] = b[i].data; return 0; }
int sceVideoOutSubmitFlip(int h, int b, uint32_t m, int64_t a) {
  (void)h; (void)m; (void)a;
  uint32_t c = buffers[b][0];
  if (buffers[b][1920 * 1080] != c) { printf("[fake] TORN\n"); exit(9); }
  if (c != last_color) printf("[fake] colour %08x\n", last_color = c);
  return 0;
}
int32_t sceAudioOutInit(void) { return 0; }
int32_t sceAudioOutOpen(int32_t u, int32_t p, int32_t i, uint32_t f, uint32_t r, uint32_t o) { (void)u; (void)p; (void)i; (void)f; (void)r; (void)o; if (fails("audio")) return (int32_t)0x80260001; open_things++; return 1; }
int32_t sceAudioOutOutput(int32_t h, const void *s) { (void)h; const int16_t *v = s; int top = 0; for (int i = 0; i < 512; i++) if (v[i] > top) top = v[i]; if (top > 7000) exit(8); loud += top > 3000; blocks++; usleep(5333); return 0; }
int32_t sceAudioOutClose(int32_t h) { (void)h; open_things--; return 0; }
int sceUserServiceInitialize(void *o) { (void)o; return (int)USER_ALREADY_INITIALIZED; }
int sceUserServiceGetLoginUserIdList(int u[4]) { u[1] = fails("user") ? -1 : 0x10000000; return 0; }
int scePadInit(void) { return 0; }
int scePadOpen(int u, int p, int i, void *o) { (void)u; (void)p; (void)i; (void)o; return (int)PAD_ALREADY_OPENED; }
int scePadGetHandle(int u, int p, int i) { (void)u; (void)p; (void)i; open_things++; return 5; }
int scePadClose(int h) { (void)h; open_things--; return 0; }
int scePadReadState(int h, PadState *s) {
  (void)h;
  static const uint32_t order[] = {0x4000, 0x2000, 0x8000, 0x1000, 0x10, 0x40, 0x80, 0x20, 0x400, 0x800, 0x100, 0x200, 2, 4, 0x100000};
  int step = reads++ / 4;
  s->connected = 1; s->left_x = s->left_y = s->right_x = s->right_y = 128;
  if (step < 2) s->left_x = step ? 255 : 0; // sticks only
  else if (step % 2) s->buttons = 0;
  else if (step / 2 - 1 < 15) s->buttons = order[step / 2 - 1];
  else s->buttons = 8;
  if (step / 2 - 1 >= 15) s->buttons = 8; // then Options stays down
  return 0;
}
