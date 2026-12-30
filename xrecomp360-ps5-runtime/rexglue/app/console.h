// SPDX-License-Identifier: GPL-3.0-or-later
// The console's functions for sound, users and pads, declared by hand. No Sony SDK header is used.
// Names come from the stubs of ps5-payload-sdk. Argument order, structures and numbers were read in the zlib-licensed SDL port for
// ps5-payload-sdk (github.com/ps5-payload-dev/SDL, branch release-2.30.x-ps5). Nothing here is official documentation.
#pragma once
#include <cstddef>
#include <cstdint>

namespace console {

struct Touch {
  uint16_t x, y;
  uint8_t finger, unknown[3];
};
struct Pad {
  uint32_t buttons;
  uint8_t stick[4];  // left x and y, right x and y, 0 is left or up
  uint8_t trigger[2];
  uint16_t unknown0;
  float orientation[4], velocity[3], acceleration[3];
  uint8_t fingers, unknown1[7];
  Touch touch[2];
  uint8_t connected;
  uint64_t time;
  uint8_t extension[16], count, unknown2[15];
  uint8_t reserve[136];  // room in case this system version writes more than is known
};
static_assert(offsetof(Pad, fingers) == 52 && offsetof(Pad, connected) == 76 && offsetof(Pad, time) == 80);
struct Vibration {
  uint8_t large, small;
};
// What scePadSetTriggerEffect takes. The same block is public in Valve's Steamworks SDK, as ScePadTriggerEffectParam.
struct TriggerEffect {
  uint32_t mode;
  uint8_t unknown[4], values[48];
};
struct TriggerEffects {
  uint8_t triggers, unknown[7];  // which of the two are changed
  TriggerEffect effect[2];       // L2, R2
};
static_assert(sizeof(TriggerEffect) == 56 && sizeof(TriggerEffects) == 120);
inline constexpr uint8_t kBothTriggers = 3;
inline constexpr uint32_t kTriggerFree = 0, kTriggerResists = 1, kTriggerGivesWay = 2, kTriggerShakes = 3;

inline constexpr int kSystemUser = 0xFF, kMainPort = 0, kS16Stereo = 1;
inline constexpr unsigned kPadAlreadyOpened = 0x80920004;
inline constexpr int kVibrationMode = 2;  // what the SDL port sets before it uses the motors

}  // namespace console

extern "C" {
int32_t sceAudioOutInit();
int32_t sceAudioOutOpen(int32_t user, int32_t port, int32_t index, uint32_t frames, uint32_t rate, uint32_t format);
int32_t sceAudioOutOutput(int32_t handle, const void* samples);  // waits until there is room
int32_t sceAudioOutClose(int32_t handle);
int sceUserServiceInitialize(void* options);
int sceUserServiceGetLoginUserIdList(int users[4]);  // -1 is an empty place
int scePadInit();
int scePadOpen(int user, int port, int index, void* options);
int scePadGetHandle(int user, int port, int index);
int scePadReadState(int handle, console::Pad* state);
int scePadSetVibrationMode(int handle, int mode);
int scePadSetVibration(int handle, const console::Vibration* speeds);
int scePadSetTriggerEffect(int handle, const console::TriggerEffects* effects);
int scePadClose(int handle);
}
