// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Console functions that PS5_Mesa needs, declared by hand. PS5_Mesa expects this file from its
// author's own toolkit; this one works with ps5-payload-sdk. No Sony SDK header was used.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define PS5_VIDEO_OUT_USER_SYSTEM 0xff
#define PS5_VIDEO_OUT_PIXEL_FORMAT_B8G8R8A8_SDR UINT64_C(0x8000000000000000)
#define PS5_VIDEO_OUT_TILING_64KB_R_X 0u
#define PS5_VIDEO_OUT_ATTRIBUTE_BYTES 80
#define PS5_VIDEO_OUT_FLIP_STATUS_WORDS 16
#define PS5_VIDEO_OUT_FLIP_STATUS_SHOWN_ARGUMENT 3
#define PS5_VIDEO_OUT_FLIP_VSYNC 1
#define PS5_VIDEO_OUT_MODE_HIGH_FRAME_RATE 15u
#define PS5_VIDEO_OUT_MODE_RESTORE 1u

struct ps5_video_out_buffer {
  void *data;
  void *metadata;
  void *reserved[2];
};

int32_t sceVideoOutOpen(int32_t user, int32_t bus, int32_t index, const void *parameter);
int32_t sceVideoOutSetFlipRate(int32_t handle, int32_t rate);
void sceVideoOutSetBufferAttribute2(void *attribute, uint64_t format, uint32_t tiling, uint32_t width, uint32_t height,
                                    uint64_t option, uint32_t dcc_control, uint64_t dcc_color);
int32_t sceVideoOutRegisterBuffers2(int32_t handle, int32_t set, int32_t first, struct ps5_video_out_buffer *buffers,
                                    int32_t count, void *attribute, int32_t category, void *option);
int32_t sceVideoOutSubmitFlip(int32_t handle, int32_t buffer, uint32_t mode, int64_t argument);
int32_t sceVideoOutGetFlipStatus(int32_t handle, uint64_t status[PS5_VIDEO_OUT_FLIP_STATUS_WORDS]);
int32_t sceVideoOutWaitVblank(int32_t handle);
int32_t sceVideoOutIsOutputSupported(int32_t handle, uint32_t mode, const void *a, const void *b, const void *c);
int32_t sceVideoOutConfigureOutput(int32_t handle, uint32_t mode, const void *a, const void *b, const void *c);

#ifdef __cplusplus
}
#endif
