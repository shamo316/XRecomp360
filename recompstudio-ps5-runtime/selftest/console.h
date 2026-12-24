// SPDX-License-Identifier: GPL-3.0-or-later
// The console functions that the test program uses, declared by hand. No Sony SDK header is used.
// Names come from the stubs of ps5-payload-sdk. Argument order, structures and numbers were read in the zlib-licensed
// SDL port for ps5-payload-sdk (github.com/ps5-payload-dev/SDL, branch release-2.30.x-ps5), which does not explain them.
// Nothing here is official documentation.
#pragma once
#include <stddef.h>
#include <stdint.h>

// Memory shared with the graphics processor
int sceKernelAllocateMainDirectMemory(size_t size, size_t alignment, int type, intptr_t *physical);
int sceKernelMapDirectMemory(void **address, size_t size, int protection, int flags, intptr_t physical, size_t alignment);
int sceKernelReleaseDirectMemory(intptr_t physical, size_t size);
#define MEMORY_TYPE 3
#define MEMORY_PROTECTION 0x33
#define MEMORY_ALIGNMENT 0x20000

// Event queue. An event is a FreeBSD struct kevent; the queue itself is opaque.
struct kevent;
typedef struct EventQueue EventQueue;
int sceKernelCreateEqueue(EventQueue **queue, const char *name);
int sceKernelWaitEqueue(EventQueue *queue, struct kevent *events, int capacity, int *count, unsigned *timeout_us);
int sceKernelDeleteEqueue(EventQueue *queue);

// Screen
typedef struct { void *data; uint64_t unknown[3]; } VideoBuffer;
typedef struct { _Alignas(8) uint8_t opaque[80]; } VideoAttribute;
_Static_assert(sizeof(VideoBuffer) == 32, "VideoBuffer");
#define VIDEO_USER 0xff
#define VIDEO_FORMAT 0x8000000022000000ull // 8 bits each, red in the lowest byte
int sceSystemServiceHideSplashScreen(void);
int sceVideoOutOpen(int user, int bus, int index, const void *options);
void sceVideoOutClose(int handle);
int sceVideoOutAddFlipEvent(EventQueue *queue, int handle, void *user_data);
int sceVideoOutDeleteFlipEvent(EventQueue *queue, int handle);
int sceVideoOutSetFlipRate(int handle, int rate);
void sceVideoOutSetBufferAttribute2(VideoAttribute *attribute, uint64_t format, uint32_t tiling, uint32_t width, uint32_t height, uint64_t option, uint32_t dcc_control, uint64_t dcc_color);
int sceVideoOutRegisterBuffers2(int handle, int set, int first, VideoBuffer *buffers, int count, VideoAttribute *attribute, int category, void *option);
int sceVideoOutSubmitFlip(int handle, int buffer, uint32_t mode, int64_t argument);

// Sound
#define AUDIO_USER 0xff
#define AUDIO_PORT_MAIN 0
#define AUDIO_S16_STEREO 1
int32_t sceAudioOutInit(void);
int32_t sceAudioOutOpen(int32_t user, int32_t port, int32_t index, uint32_t frames, uint32_t rate, uint32_t format);
int32_t sceAudioOutOutput(int32_t handle, const void *samples); // waits until there is room
int32_t sceAudioOutClose(int32_t handle);

// Users and controller
#define USER_ALREADY_INITIALIZED 0x80960003u
#define PAD_ALREADY_OPENED 0x80920004u
int sceUserServiceInitialize(void *options);
int sceUserServiceGetLoginUserIdList(int users[4]); // -1 is an empty place
typedef struct { uint16_t x, y; uint8_t finger, unknown[3]; } PadTouch;
typedef struct {
  uint32_t buttons;
  uint8_t left_x, left_y, right_x, right_y, l2, r2;
  uint16_t unknown0;
  float orientation[4], velocity[3], acceleration[3];
  uint8_t fingers, unknown1[7];
  PadTouch touch[2];
  uint8_t connected;
  uint64_t time;
  uint8_t extension[16], count, unknown2[15];
  uint8_t reserve[136]; // room in case this system version writes more than is known
} PadState;
_Static_assert(offsetof(PadState, fingers) == 52 && offsetof(PadState, connected) == 76 && offsetof(PadState, time) == 80, "PadState");
int scePadInit(void);
int scePadOpen(int user, int port, int index, void *options);
int scePadGetHandle(int user, int port, int index);
int scePadReadState(int handle, PadState *state);
int scePadClose(int handle);

// Console
int sceKernelGetHwModelName(char *name);
