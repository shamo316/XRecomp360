# PS5 reference: what it changes

Milestone 4.1. Date: 24 December 2026. Everything here was read in the source, not run. Statements about how a console behaves are the authors' own comments. They tested on firmware 13.60.

**What was compared**

| Part | Commit | Licence |
|---|---|---|
| [gta4-ps5](https://github.com/elripalda/gta4-ps5), a ReXGlue 0.9.0 fork | `85fb601a` | GPL-3.0 |
| [mp3-ps5](https://github.com/elripalda/mp3-ps5), which patches that fork for Max Payne 3 | `02605845` | GPL-3.0 |
| Crackdown patches that mp3-ps5 downloads | not opened | GPL-2.0-only. **Do not use** |
| ps5-plume-triangle, the graphics toolchain | `d54d9adb` | Mixed, no licence file at its root |
| PS5 payload SDK, headers and stubs | `dfcd88c5` | GPL-3.0-or-later; its FreeBSD headers are BSD |
| [ReXGlue 0.15.0](https://github.com/rexglue/rexglue-sdk) | `0a5135fa` | BSD-3-Clause |

The changes come from `patches/liberty-ps5.patch`. It touches 190 files, and 94 of them belong to ReXGlue. The rest are for GTA IV. **Every change below is GPL-3.0.** The facts can be used to write new code. Copied code makes the receiving project GPL-3.0.

## 1. Changes to ReXGlue, by area

Paths are inside `glue/rexglue-sdk-main/`. The last column says what 0.15.0 already offers.

| Area | Files | What it does | In 0.15.0 |
|---|---|---|---|
| One program | `CMakeLists.txt`, `cmake/rexglue_helpers.cmake`, `src/core`, `src/system`, `src/graphics`, `src/ui`, `src/audio`, `src/input` and `thirdparty` `CMakeLists.txt`, `src/system/gpu_plugin_loader.cpp` | Makes the runtime static, calls the graphics code directly, uses the small code model | Works without source changes, see the prototype |
| Platform names | `include/rex/platform.h`, `include/rex/ps5_compat.h`, `thirdparty/crypto/sha256.cpp`, `thirdparty/renderdoc/renderdoc_app.h`, `src/system/mmio_handler.cpp`, `include/rex/system/mmio_handler.h` | Adds `REX_PLATFORM_PS5` and maps Linux names to FreeBSD ones | Missing. Same small change needed |
| C library gaps | `src/core/ps5_libc_extras.c`, `include/rex/string/numeric.h`; outside the SDK `ps5/tools/ps5_stat.c`, `ps5_emutls.c`, `ps5_relro_pad.c` | Supplies functions the console's C library lacks | `numeric.h` already has a fallback, for Mac only |
| Guest memory | `src/system/xmemory.cpp`, `include/rex/system/xmemory.h` | Puts the 4.5 GB guest map in direct memory, then checks that its mirrored views agree | Shared layout exists. The 16 KB page case is solved for Mac by `REX_PHYSICAL_OFFSET_IN_CODE` |
| Host memory | `src/core/memory_posix.cpp`, `src/core/mapped_memory_posix.cpp` | No `MAP_FIXED_NOREPLACE`; reads files instead of mapping them, up to 512 MB | Mac already avoids the flag. File mapping needs a change |
| Threads | `src/core/threading_posix.cpp`, `include/rex/thread.h`, `src/system/xthread.cpp`, `include/rex/system/xthread.h`, `src/system/xobject.cpp` | Large stacks in direct memory, user signals, no eventfd, affinity or robust mutexes | Mac already uses user signals and has no eventfd, affinity or robust mutexes |
| Locks | `include/rex/thread/mutex.h`, `src/core/mutex.cpp`, `include/rex/ppc/context.h`, `src/kernel/xboxkrnl/xboxkrnl_rtl.cpp` | Spin lock for the global lock; keeps its depth in the thread context, because thread-local storage is slow there | Not compared line by line |
| Fibers | `src/core/fiber_posix.cpp`, `include/rex/thread/fiber.h` | Own x86-64 switch, because the system one does not switch | Missing. Still uses `swapcontext` |
| Faults | `src/core/exception_handler_posix.cpp` | Reads registers at the console's offsets and also handles `SIGBUS` | Missing. The two files that read registers fail the compile check |
| Clock | `src/core/clock_posix.cpp`, `src/core/clock.cpp`, `include/rex/chrono/chrono.h` | CPU time counter with the frequency from `sceKernelGetTscFrequency` | Missing |
| Vulkan start | `src/ui/vulkan/vulkan_instance.cpp`, `include/rex/ui/vulkan/instance.h`, `include/rex/ui/vulkan/functions/device_1_0.inc`, `instance_khr_display.inc` | Uses the linked RADV driver instead of a loader library | Missing. Still loads a library by name |
| Display | `src/ui/vulkan/vulkan_presenter.cpp`, `src/ui/presenter.cpp`, `include/rex/ui/presenter.h`, `include/rex/ui/surface.h`, `surface_ps5.h`, `src/ui/surface_ps5.cpp` | Draws to the TV through `VK_KHR_display`; avoids showing a frame twice | Missing. `NativeWindow` has no type for a screen |
| Graphics memory | `src/ui/vulkan/memory_recycler.inc`, `src/ui/vulkan/vulkan_device.cpp`, `include/rex/ui/vulkan/device.h` | Reuses freed memory, because each allocation is a slow system call | Has a Vulkan memory allocator. Not measured |
| Graphics cost | `src/graphics/shared_memory.cpp`, `command_processor.cpp`, `graphics_system.cpp`, `pipeline/texture/cache.cpp`, `vulkan/command_processor.cpp`, `vulkan/shared_memory.cpp`, matching headers, `src/ui/vulkan/command_counters.inc` | Fewer locks and more counters | Rewritten since 0.9.0 |
| Sound | `src/audio/ps5/ps5_audio_driver.cpp`, `include/rex/audio/ps5/ps5_audio_driver.h`, `src/audio/sdl/sdl_audio_system.cpp` | `sceAudioOut`, 48 kHz stereo, 256 samples at a time | Interface fits: `IAudioDriver` |
| Controller | `src/input/ps5/ps5_input_driver.cpp`, `include/rex/input/ps5/ps5_input_driver.h`, `src/input/input_system.cpp`, `sony_feedback.cpp`, matching headers, `src/kernel/xam/xam_input.cpp` | `scePad`, light bar, triggers, vibration | Interface fits for buttons and vibration. No light bar or triggers |
| Events | `src/ui/window_sdl.cpp`, `src/ui/window.cpp` | SDL with a dummy screen, only for events | Interface fits: `IUIDriver`. SDL is not needed |
| Start and exit | `src/ui/windowed_app_main_sdl.cpp`, `src/ui/rex_app.cpp`, `src/core/logging.cpp` | Hides the splash screen, restarts through a system service, skips clean-up, writes the log every 2 s | Fits: `App` hooks and `platform::Relaunch` |
| Files | `src/core/filesystem.cpp`, `src/core/filesystem_posix.cpp`, `include/rex/filesystem/direct_io.h`, `src/filesystem/devices/disc_image_device.cpp`, `disc_image_entry.cpp`, `disc_image_file.cpp`, `disc_image_device.h` | Uses `/app0`; reads disc images without mapping them, because mapping an 8 GB image froze the console | Paths can be set. Disc images are still mapped (`src/filesystem/container.cpp`) |
| Dialogs | `src/kernel/xam/xam_ui.cpp`, `include/rex/ui/pad_dialog_style.h`, `src/kernel/xam/xam_info.cpp` | Message boxes and a keyboard that work with a controller | Not compared |
| Generated code | `resources/templates/codegen/init_h.inja`, `resources/templates/test/ppc_config_h.inja`, `include/rex/ppc/function.h` | Fused multiply rounding, cheaper interrupt-state reads | Not compared |
| Diagnostics | `include/rex/ps5_diag.h`, `src/core/ps5_diag.cpp`, `include/rex/frame_stats.h`, `src/kernel/crt/memory.cpp`, `src/kernel/xboxkrnl/xboxkrnl_video.cpp` | Counters and crash logs | Has its own counters and crash reports |
| Upscaling | `cmake/rexglue_fidelityfx.cmake` | FidelityFX for GTA IV | Not needed |

## 2. The picture problem

**gta4-ps5 does not run ReXGlue's general Xbox 360 renderer on the PS5.** It has its own renderer that only works for GTA IV. mp3-ps5 turns the general one back on and links it in. Among the code inspected here, it is the only sign that this renderer can work on a PS5, and it needed a lot of repair for one game.

That matters for option B: the 0.9.0 framework alone gives no picture for N3. It would also need the Max Payne 3 changes, and part of those come from the Crackdown patches we must avoid.

Some of those repairs are already in 0.15.0:

| Repair in mp3-ps5 | In 0.15.0 |
|---|---|
| Texture brightness exponent read from the wrong word, making the game dark | Reads the right word (`spirv_translator_fetch.cpp`) |
| Transparency by coverage lost in one render path | Merged in both paths (`spirv_translator_rb.cpp`) |
| Integer texture formats read as fractions | Has integer scaling (`pipeline/texture/cache.cpp`) |
| New descriptors for every constant change | Uses dynamic uniform buffers (`vulkan/command_processor.cpp`) |
| Stored shaders translated one at a time | Translates on several threads (`translation_threads.h`) |
| Timer queue polls | Sleeps until the next timer (`timer_queue.cpp`) |
| Looping sound stops with "invalid loop interval" | That check no longer exists (`kernel/xma/context.cpp`) |
| Compiled driver pipelines kept between runs | **Still missing.** Pipelines are created with no driver cache |
| Pages rewritten every frame are protected again each time | **Still missing.** No such rule was found |
| Second thread for graphics uploads | **Still missing** |

This was checked by reading. It does not show that 0.15.0 is fast enough on a console.

## 3. Changes outside ReXGlue

| Part | Use |
|---|---|
| `ps5/cmake/ps5-toolchain.cmake` | Zen 2 settings, emulated thread-local storage |
| `ps5/payload/installer` | Separate program that copies large game files |
| `ps5/payload/trophies`, `ps5/package/hub`, `mp3-recomp/src/ps5` | Trophies, menus, textures and installers for those games |
| `ps5/tools/ps5_package.sh`, `ci/ps5_package_mp3.sh` | Links, then makes a fake-signed app folder. **Not used or copied here** |

The 0.9.0 and 0.15.0 releases are 781 commits apart, with 1,728 changed files in the source, headers and build scripts. Only 11 of the 94 files still exist under the same path, so the reference patch cannot be applied to 0.15.0. Each area has to be written again.
