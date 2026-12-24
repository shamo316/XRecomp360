// SPDX-License-Identifier: GPL-3.0-or-later
// PS5 RecompForge console test: shows three colours, plays three tones, then reads the controller.
// It changes nothing on the console except its own log file.
#include <errno.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <sys/event.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "console.h"
#ifdef __PROSPERO__
#include <ps5/kernel.h>
#define LOG_FOLDER "/data/recompforge"
/// Looked up while running, because only some kinds of process have this function.
static int (*find_model_name(void))(char *) {
  intptr_t f = kernel_dynlib_dlsym(-1, 0x1, "sceKernelGetHwModelName");
  if (!f) f = kernel_dynlib_dlsym(-1, 0x2001, "sceKernelGetHwModelName");
  return (int (*)(char *))f;
}
#else
uint32_t kernel_get_fw_version(void);
static int (*find_model_name(void))(char *) { return sceKernelGetHwModelName; }
#define LOG_FOLDER "."
#endif
#ifndef COLOR_SECONDS
#define COLOR_SECONDS 3.0
#define CONTROLLER_SECONDS 90.0
#define HOLD_SECONDS 2.0
#endif

static FILE *log_file;
static void say(const char *format, ...) {
  char line[400];
  va_list list;
  va_start(list, format);
  vsnprintf(line, sizeof line, format, list);
  va_end(list);
  printf("%s\n", line);
  fflush(stdout);
  if (log_file) { fprintf(log_file, "%s\n", line); fflush(log_file); }
}

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}

// Screen. Every picture is one colour, so the order in which the console stores pixels does not matter.
enum { WIDTH = 1920, HEIGHT = 1080, BUFFER_SIZE = 16 << 20 }; // a buffer needs about 9.5 MB
static struct {
  bool ready;
  int handle, shown;
  intptr_t physical;
  uint32_t *pixels[2], color[2];
  EventQueue *queue;
  int64_t frame;
  unsigned confirmed, late;
} video = {.handle = -1};

static bool worked(const char *name, int result) {
  if (result < 0 || result > 0) say("  %s failed: 0x%08x", name, (unsigned)result);
  return result == 0;
}

static void video_close(void) {
  if (video.handle >= 0) {
    if (video.queue) sceVideoOutDeleteFlipEvent(video.queue, video.handle);
    sceVideoOutClose(video.handle);
  }
  if (video.queue) sceKernelDeleteEqueue(video.queue);
  if (video.physical) sceKernelReleaseDirectMemory(video.physical, 2 * BUFFER_SIZE);
  video.ready = false;
}

static bool video_open(void) {
  int splash = sceSystemServiceHideSplashScreen();
  if (splash) say("  Hiding the splash screen returned 0x%08x", (unsigned)splash);
  video.handle = sceVideoOutOpen(VIDEO_USER, 0, 0, NULL);
  if (video.handle < 0) { say("  sceVideoOutOpen failed: 0x%08x", (unsigned)video.handle); return false; }
  void *memory = NULL;
  if (!worked("sceKernelAllocateMainDirectMemory", sceKernelAllocateMainDirectMemory(2 * BUFFER_SIZE, MEMORY_ALIGNMENT, MEMORY_TYPE, &video.physical))) return false;
  if (!worked("sceKernelMapDirectMemory", sceKernelMapDirectMemory(&memory, 2 * BUFFER_SIZE, MEMORY_PROTECTION, 0, video.physical, MEMORY_ALIGNMENT))) return false;
  VideoBuffer buffers[2] = {{.data = memory}, {.data = (char *)memory + BUFFER_SIZE}};
  for (int i = 0; i < 2; i++) { video.pixels[i] = buffers[i].data; video.color[i] = 0; memset(video.pixels[i], 0, BUFFER_SIZE); }
  if (!worked("sceKernelCreateEqueue", sceKernelCreateEqueue(&video.queue, "recompforge flip"))) return false;
  if (!worked("sceVideoOutAddFlipEvent", sceVideoOutAddFlipEvent(video.queue, video.handle, NULL))) return false;
  if (!worked("sceVideoOutSetFlipRate", sceVideoOutSetFlipRate(video.handle, 0))) return false;
  VideoAttribute attribute = {0};
  sceVideoOutSetBufferAttribute2(&attribute, VIDEO_FORMAT, 0, WIDTH, HEIGHT, 0, 0, 0);
  int set = sceVideoOutRegisterBuffers2(video.handle, 0, 0, buffers, 2, &attribute, 0, NULL);
  if (set < 0) { say("  sceVideoOutRegisterBuffers2 failed: 0x%08x", (unsigned)set); return false; }
  return video.ready = true;
}

static uint32_t rgb(unsigned r, unsigned g, unsigned b) { return 0xff000000u | b << 16 | g << 8 | r; }

/// Shows one colour and waits for the screen. Without a screen it only waits.
static void show(uint32_t color) {
  if (!video.ready) { usleep(16000); return; }
  int i = video.frame % 2;
  if (video.color[i] != color) {
    for (size_t p = 0; p < BUFFER_SIZE / 4; p++) video.pixels[i][p] = color;
    video.color[i] = color;
  }
  atomic_thread_fence(memory_order_seq_cst);
  int result = sceVideoOutSubmitFlip(video.handle, i, 1, video.frame);
  if (result) { worked("sceVideoOutSubmitFlip", result); video.ready = false; return; }
  video.frame++;
  struct kevent event;
  int count = 0;
  unsigned timeout = 1000000;
  if (sceKernelWaitEqueue(video.queue, &event, 1, &count, &timeout) == 0 && count > 0) { video.confirmed++; return; }
  if (++video.late == 3) { say("  The screen did not confirm a picture for 3 seconds. Going on without it."); video.ready = false; }
}

// Sound: 48 kHz stereo in blocks of 256, on its own thread because the output call waits.
enum { RATE = 48000, FRAMES = 256 };
static atomic_int tone_hz;
static atomic_bool sound_stop;
static atomic_uint sound_blocks, sound_error;
static int sound_handle = -1;

static void *sound_run(void *unused) {
  (void)unused;
  _Alignas(64) static int16_t samples[FRAMES * 2];
  float phase = 0, volume = 0;
  int hz = 440;
  while (!atomic_load(&sound_stop)) {
    int wanted = atomic_load(&tone_hz);
    if (wanted) hz = wanted;
    for (int i = 0; i < FRAMES; i++) {
      volume += ((wanted ? 6000.f : 0.f) - volume) * 0.005f; // no clicks
      phase += 2.f * hz / RATE;
      if (phase >= 1.f) phase -= 2.f;
      float wave = 4.f * phase * (1.f - (phase < 0 ? -phase : phase)); // close to a sine
      samples[2 * i] = samples[2 * i + 1] = (int16_t)(wave * volume);
    }
    int result = sceAudioOutOutput(sound_handle, samples);
    if (result < 0) { atomic_store(&sound_error, (unsigned)result); break; }
    atomic_fetch_add(&sound_blocks, 1);
  }
  return NULL;
}

static bool sound_open(pthread_t *thread) {
  int result = sceAudioOutInit();
  if (result) say("  sceAudioOutInit returned 0x%08x", (unsigned)result); // may only mean that it was started before
  sound_handle = sceAudioOutOpen(AUDIO_USER, AUDIO_PORT_MAIN, 0, FRAMES, RATE, AUDIO_S16_STEREO);
  if (sound_handle < 1) { say("  sceAudioOutOpen failed: 0x%08x", (unsigned)sound_handle); return false; }
  result = pthread_create(thread, NULL, sound_run, NULL);
  if (result) { say("  The sound thread did not start: error %d", result); sceAudioOutClose(sound_handle); return false; }
  return true;
}

// Controller
static const struct { uint32_t bit; const char *name; uint8_t r, g, b; int hz; } buttons[] = {
  {0x4000, "Cross", 0, 80, 255, 262}, {0x2000, "Circle", 255, 0, 0, 294}, {0x8000, "Square", 255, 80, 200, 330}, {0x1000, "Triangle", 0, 220, 100, 349},
  {0x0010, "Up", 255, 255, 255, 392}, {0x0040, "Down", 60, 60, 60, 440}, {0x0080, "Left", 255, 220, 0, 494}, {0x0020, "Right", 255, 120, 0, 523},
  {0x0400, "L1", 0, 255, 255, 587}, {0x0800, "R1", 140, 0, 255, 659}, {0x0100, "L2", 0, 120, 120, 698}, {0x0200, "R2", 80, 0, 140, 784},
  {0x0002, "L3", 120, 60, 0, 880}, {0x0004, "R3", 120, 120, 0, 988}, {0x100000, "Touch pad", 180, 255, 180, 1047}, {0x0008, "Options", 0, 0, 0, 1175},
};
enum { BUTTONS = sizeof buttons / sizeof *buttons, OPTIONS = 0x0008 };
static int pads[4], pad_count;

static bool pads_open(void) {
  int result = sceUserServiceInitialize(NULL);
  if (result && (unsigned)result != USER_ALREADY_INITIALIZED) say("  sceUserServiceInitialize returned 0x%08x", (unsigned)result);
  if ((result = scePadInit())) say("  scePadInit returned 0x%08x", (unsigned)result);
  int users[4] = {-1, -1, -1, -1};
  if (!worked("sceUserServiceGetLoginUserIdList", sceUserServiceGetLoginUserIdList(users))) return false;
  for (int i = 0; i < 4; i++) {
    if (users[i] == -1) continue;
    int pad = scePadOpen(users[i], 0, 0, NULL);
    if ((unsigned)pad == PAD_ALREADY_OPENED) pad = scePadGetHandle(users[i], 0, 0);
    if (pad < 0) say("  scePadOpen failed for user place %d: 0x%08x", i + 1, (unsigned)pad);
    else pads[pad_count++] = pad;
  }
  if (!pad_count) say("  No controller could be opened. Is a user signed in?");
  return pad_count > 0;
}

/// Returns true when at least one button arrived.
static bool controller_test(void) {
  uint32_t seen = 0, before = 0;
  uint8_t low[4] = {255, 255, 255, 255}, high[4] = {0};
  unsigned reads = 0, failures = 0, last_failure = 0;
  double start = now(), held = 0;
  bool finished = false;
  while (!finished && now() - start < CONTROLLER_SECONDS) {
    uint32_t pressed = 0;
    uint8_t stick[4] = {128, 128, 128, 128};
    for (int i = 0; i < pad_count; i++) {
      PadState state = {0};
      int result = scePadReadState(pads[i], &state);
      if (result) { failures++; last_failure = (unsigned)result; continue; }
      if (!state.connected) continue;
      reads++;
      pressed |= state.buttons;
      uint8_t values[4] = {state.left_x, state.left_y, state.right_x, state.right_y};
      for (int s = 0; s < 4; s++) {
        if (values[s] < low[s]) low[s] = values[s];
        if (values[s] > high[s]) high[s] = values[s];
        if (values[s] < 96 || values[s] > 160) stick[s] = values[s];
      }
    }
    uint32_t color = rgb(stick[0], stick[1], stick[2]);
    int hz = 0;
    for (int b = 0; b < BUTTONS; b++) {
      if (!(pressed & buttons[b].bit)) continue;
      color = rgb(buttons[b].r, buttons[b].g, buttons[b].b);
      hz = buttons[b].hz;
      if (!(before & buttons[b].bit)) say("  %s", buttons[b].name);
      seen |= buttons[b].bit;
    }
    before = pressed;
    atomic_store(&tone_hz, hz);
    show(color);
    if (!(pressed & OPTIONS)) held = 0;
    else if (!held) held = now();
    else if (now() - held >= HOLD_SECONDS) finished = true;
  }
  atomic_store(&tone_hz, 0);
  int count = 0;
  for (int b = 0; b < BUTTONS; b++) if (seen & buttons[b].bit) count++;
  say("  %d of %d buttons arrived. %u readings, %u failed.", count, (int)BUTTONS, reads, failures);
  if (count < BUTTONS) for (int b = 0; b < BUTTONS; b++) if (!(seen & buttons[b].bit)) say("  Not seen: %s", buttons[b].name);
  if (failures) say("  Last reading error: 0x%08x", last_failure);
  if (reads) say("  Stick range: left x %d to %d, left y %d to %d, right x %d to %d, right y %d to %d", low[0], high[0], low[1], high[1], low[2], high[2], low[3], high[3]);
  if (!finished) say("  Ended by the time limit.");
  return count > 0;
}

int main(void) {
  if (mkdir(LOG_FOLDER, 0777) && errno != EEXIST) printf("The log folder could not be made: error %d\n", errno);
  log_file = fopen(LOG_FOLDER "/selftest.log", "w");
  say("PS5 RecompForge console test, build %s", BUILD);
  char model[1024] = "";
  int (*model_name)(char *) = find_model_name();
  if (!model_name || model_name(model) || !model[0]) strcpy(model, "model not known");
  unsigned system = kernel_get_fw_version();
  say("Console: %s, system %x.%02x", model, system >> 24, system >> 16 & 0xff);
  if (!log_file) say("The log file could not be written. This text is the only record.");

  say("Screen: opening");
  bool screen = video_open();
  say("Sound: opening");
  pthread_t thread;
  bool sound = sound_open(&thread);
  static const struct { const char *name; uint8_t r, g, b; int hz; } steps[] = {{"red, low tone", 255, 0, 0, 440}, {"green, middle tone", 0, 255, 0, 554}, {"blue, high tone", 0, 0, 255, 659}};
  for (int s = 0; s < 3; s++) {
    say("Now: %s", steps[s].name);
    atomic_store(&tone_hz, steps[s].hz);
    for (double end = now() + COLOR_SECONDS; now() < end;) show(rgb(steps[s].r, steps[s].g, steps[s].b));
  }
  atomic_store(&tone_hz, 0);

  say("Controller: opening");
  bool controller = pads_open();
  if (controller) {
    say("Press every button and move both sticks. Hold Options for 2 seconds to finish.");
    controller = controller_test();
  }

  if (sound) {
    atomic_store(&sound_stop, true);
    pthread_join(thread, NULL);
    sceAudioOutClose(sound_handle);
    if (atomic_load(&sound_error)) { say("  sceAudioOutOutput failed: 0x%08x", atomic_load(&sound_error)); sound = false; }
    if (!atomic_load(&sound_blocks)) sound = false;
  }
  for (int i = 0; i < pad_count; i++) scePadClose(pads[i]);
  screen = screen && video.ready && video.confirmed;
  say("  %u pictures confirmed, %u late. %u sound blocks played.", video.confirmed, video.late, atomic_load(&sound_blocks));
  video_close();
  say("RESULT screen=%s sound=%s controller=%s", screen ? "ok" : "FAILED", sound ? "ok" : "FAILED", controller ? "ok" : "FAILED");
  say("\"ok\" means that the console accepted it. Only you can say what you saw and heard.");
  if (log_file) fclose(log_file);
  return screen && sound && controller ? 0 : 1;
}
