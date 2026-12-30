// SPDX-License-Identifier: GPL-3.0-or-later
// Stands in for the console's sound, users and pads, so app/console_drivers.cpp can run on Linux.
// One user is signed in. From the first reading on, the pad presses one button after the other, moves its sticks and triggers, is gone
// for a moment, and then holds Options.
#define _GNU_SOURCE
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec * 1e-9;
}

static double next_block;
int32_t sceAudioOutInit(void) { return 0; }
int32_t sceAudioOutOpen(int32_t user, int32_t port, int32_t index, uint32_t frames, uint32_t rate, uint32_t format) {
  next_block = now();
  return user == 255 && port == 0 && index == 0 && frames == 256 && rate == 48000 && format == 1 ? 5 : (int32_t)0x80260001;
}
int32_t sceAudioOutOutput(int32_t handle, const void* samples) {
  if (handle != 5 || (uintptr_t)samples % 64) return (int32_t)0x80260002;
  next_block += 256 / 48000.0;
  const double wait = next_block - now();
  if (wait > 0) nanosleep(&(struct timespec){0, (long)(wait * 1e9)}, NULL);
  else next_block = now();
  return 256;
}
int32_t sceAudioOutClose(int32_t handle) { return handle == 5 ? 0 : -1; }

int sceUserServiceInitialize(void* options) { (void)options; return (int)0x80960003; }
int sceUserServiceGetLoginUserIdList(int users[4]) { users[0] = 77; users[1] = users[2] = users[3] = -1; return 0; }

static double pad_start;
static int mode;
int scePadInit(void) { return 0; }
int scePadOpen(int user, int port, int index, void* options) { (void)options; return user == 77 && !port && !index ? (int)0x80920004 : -1; }
int scePadGetHandle(int user, int port, int index) { return user == 77 && !port && !index ? 9 : -1; }
int scePadReadState(int handle, uint8_t* state) {
  if (handle != 9) return -1;
  static const uint32_t buttons[] = {0x4000, 0x2000, 0x8000, 0x1000, 0x10, 0x40, 0x80, 0x20, 0x400, 0x800, 2, 4, 0x100000, 8, 0x100, 0x200};
  if (!pad_start) pad_start = now();
  const double t = now() - pad_start;
  memset(state, 0, 96);
  memset(state + 4, 128, 4);
  state[76] = 1;
  if (getenv("FAKE_PAD_PRESSES")) {  // these buttons, for a quarter of every two seconds, and nothing else
    const uint32_t pressed = t - (long)(t / 2) * 2 < 0.25 ? (uint32_t)strtoul(getenv("FAKE_PAD_PRESSES"), NULL, 16) : 0;
    return memcpy(state, &pressed, 4), 0;
  }
  const char* script = getenv("FAKE_PAD_SCRIPT");
  if (script) {  // seconds:buttons:L2:R2, one after the other with spaces, each until the next one.
    double from;
    unsigned pressed, l2, r2;
    int length;
    for (; sscanf(script, "%lf:%x:%u:%u%n", &from, &pressed, &l2, &r2, &length) == 4 && from <= t; script += length) memcpy(state, &pressed, 4), state[8] = l2, state[9] = r2;
    return 0;
  }
  const unsigned step = (unsigned)(t / 0.25);
  if (step / 2 < 16) {  // pressed for a quarter of a second, then released
    const uint32_t pressed = step % 2 ? 0 : buttons[step / 2];
    memcpy(state, &pressed, 4);
    state[8] = pressed == 0x100 ? 255 : 0;
    state[9] = pressed == 0x200 ? 255 : 0;
  } else if (t < 10) {
    memset(state + 4, (int)((t - 8) / 2 * 255.99), 4);
  } else if (t < 11) {
    state[76] = 0;
  } else {
    state[0] = 8;
  }
  return 0;
}
int scePadSetVibrationMode(int handle, int value) { mode = value; return handle == 9 ? 0 : -1; }
int scePadSetVibration(int handle, const uint8_t* speeds) {
  fprintf(stderr, "[fake] motors %d %d\n", speeds[0], speeds[1]);
  return handle == 9 && mode == 2 ? 0 : -1;
}
int scePadSetTriggerEffect(int handle, const uint8_t* effects) {
  fprintf(stderr, "[fake] triggers %d: %d %d %d, %d %d %d\n", effects[0], effects[8], effects[16], effects[17], effects[64], effects[72], effects[73]);
  return handle == 9 && effects[0] == 3 ? 0 : -1;
}
int scePadClose(int handle) { return handle == 9 ? 0 : -1; }
