# PS5 runtime for PS5 RecompForge

Experimental PS5 code for ReXGlue 0.16.1, under GPL-3.0-or-later (`LICENSE`). **Several games were played on a console with 0.16.0, and nothing has run on one with 0.16.1 yet, see Games in the README of the project and `ps5-status.json`. The results of the test programs below are from 0.15.0.** With `REXGLUE_VERSION=0.15.0` the scripts in `rexglue` use the older patches. It is separate from the Mac app. **It holds test programs and the build of ReXGlue that the games use. The first real game, N3, ran on a console on 24 December 2026.** The console test ran on a PS5 (system 13.60) on 23 December 2026, and the console accepted every part. The system test passed there too, 32 of 32 checks.

## The console test

It shows red, green and blue, plays a tone with each, and then reads the controller. It is a homebrew program for a PS5 that is already jailbroken. It is not signed, is not a `.pkg`, holds no game data, and writes one file: `/data/recompforge/selftest.log`.

### Run it

1. Copy the folder `out/homebrew` to the top level of a USB stick (exFAT or FAT32), so that the stick has `homebrew/RecompForgeTest/eboot.elf`. Put the stick in the PS5. Or copy `RecompForgeTest` to `/data/homebrew/` by FTP.
2. Jailbreak the console as usual and start [websrv](https://github.com/ps5-payload-dev/websrv), the homebrew launcher.
3. On the Mac, open `http://<address of the PS5>:8080` and start RecompForgeTest. The page shows the program's text.

websrv matters: its source starts a homebrew program inside an app that owns the screen. Whether a program sent straight to port 9021 gets the screen is not known.

### What should happen

| Time | Screen | Sound |
|---|---|---|
| 0 to 3 s | Red | Low tone |
| 3 to 6 s | Green | Middle tone |
| 6 to 9 s | Blue | High tone |
| Then, up to 90 s | Grey. Each button has its own colour, and the sticks tint the grey | A note while a button is held |

Hold Options for 2 seconds to finish. The last lines start with `RESULT`. There "ok" means that the console accepted the calls. Only a person can say what was seen and heard. If a part fails, the program names the call and its error number and goes on with the other parts.

If the screen stays black, press the PS button and close the app. The time limit also ends the program after about 100 seconds.

## The system test

`RecompForgeSystem` checks what ReXGlue 0.15.0 needs from the system: the 4.5 GB guest memory with its 9 views, 512 MB of it filled, page protection and faults, direct memory, threads, fibers, clock and files. It is started like the console test. It draws nothing, so only its text matters. It should end within a minute with a line that starts with `RESULT`. It writes `/data/recompforge/systest.log` and about 128 MB of test files, which it removes. If the console stops it, the last "Now:" line tells where.

## The ReXGlue test

`rexglue/` holds the PS5 changes to ReXGlue 0.16.1 and a program that checks them and then runs a small recompiled Xbox 360 program that was made up for this. **Build `f0caba77` passed 20 of 20 checks on a PS5 on 23 December 2026, and the recompiled program ran there.** Graphics, sound and the controller came later, see below.

| Path | Use |
|---|---|
| `rexglue/rexglue-0.16.1.patch` | Changes to ReXGlue's own files (BSD-3-Clause). It holds what the five patches for 0.15.0 did, as far as 0.16.1 does not do it itself |
| `rexglue/rexglue-0.15.0.patch` | The same for 0.15.0, with the next three and `rexglue-0.15.0-button-icons.patch` |
| `rexglue/rexglue-0.15.0-discs-and-prompts.patch` | Changes discs without a question, and makes the windows of a game readable on a TV and usable with a controller |
| `rexglue/rexglue-0.15.0-linked-modules.patch` | Links the DLL files of a game into the program and loads those that the main executable needs |
| `rexglue/rexglue-0.15.0-whole-numbers-and-large-packages.patch` | Copies pictures as whole numbers when a game asks for it, reads packages of any size, and repairs a crash while a thread starts |
| `rexglue/src/` | New files for its `src/base` |
| `rexglue/app/` | The program, its build file and the linker script |
| `rexglue/app/saves_main.cpp` | A small app that checks on a console, with the same code as a game, whether saves survive deleting the app. `MAIN=saves_main.cpp APP_ID=PPSA99876 rexglue/build-on-mac.sh` builds it |
| `rexglue/build-on-mac.sh` | Builds the app into `rexglue/out/PPSA99872`. Run `graphics/build-on-mac.sh` first, which makes the driver. With `test` it runs the program on Linux instead |
| `rexglue/tools/` | Writes the made-up Xbox 360 program and the patch file |

The test is now an installed app that also shows a moving picture through ReXGlue's graphics code and the driver of `graphics/`. **Build `32fb77e5` passed 26 of 27 checks on a console. Build `61ff91fd`, which also draws with Xbox 360 shaders, passed all 29. Build `8e222899`, which adds sound, the controller and a 300 MB file, passed all 33.** `rexglue/build-game.sh` builds a real game the same way, and the PS5 Builder page of the app runs it; N3 ran on the console on 24 December 2026, with the first mission finished and the save loaded after a restart. `make-pkg.sh` packs an app folder into a fake-signed `.pkg`. The test program installed and passed 33 of 33 that way on 24 December 2026; the N3 package was installed and played there the same day. Copy the whole folder `PPSA99872` to `/data/homebrew/` and start its tile. It writes `test.log` into its own folder and ends within 90 seconds with a line that starts with `RESULT`.

A crash prints distances from the program's start. Look them up in the build machine with `llvm-symbolizer-20 --obj=/root/ps5rex/symbols/<build>.elf 0x<distance>`.

## The graphics test

`graphics/` builds the RADV Vulkan driver of PS5_Mesa for the PS5 and a program that draws a triangle with it. **Started by websrv it fails on 13.60, because the console's graphics library refuses to start there. The app version passed all 14 checks on 13.60 (24 December 2026).** The games use this driver.

| Path | Use |
|---|---|
| `graphics/include/ps5platform/`, `graphics/src/` | The few things that PS5_Mesa expects from its author's toolkit |
| `graphics/build-driver.sh`, `graphics/build-test.sh` | Build the driver and the program inside Linux |
| `graphics/app/`, `graphics/src/app_ps5.c`, `graphics/build-app.sh` | The same test as an installed app, fake-signed |
| `graphics/build-on-mac.sh` | Runs all and writes `graphics/out/RecompForgeGraphics` (for websrv) and `graphics/out/PPSA99871` (the app) |
| `graphics/build-app.sh`, `graphics/pack-app.sh` | Link the app, and turn a linked program into the folder of an app |
| `graphics/test-on-linux.sh` | Runs the program in Linux with a software renderer, and with the driver's own model of the console |

Before the first build, the build machine needs the PS5_Mesa source in `/root/radv/src` with its commit in a file `.revision`, Meson 1.6.1 in `/root/meson`, and the packages in `../docs/dependencies.md`.

Copy the folder `RecompForgeGraphics` to `/data/homebrew/` and start it like the console test. It shows a turning triangle for 20 seconds, writes `/data/recompforge/graphics/test.log` and ends within 90 seconds. Crash distances are looked up in `/root/radv/work/test/<build>.elf`.

## Build

| Command | Use |
|---|---|
| `../ThirdParty/ps5-check/start.sh` | Starts the Linux build system. `start.sh stop` stops it |
| `./build-on-mac.sh` | Builds both programs into `out/homebrew`, and runs the system test in Linux |
| `tests/run.sh` | Runs the program's logic on the Mac against a stand-in console, with five cases |

The build uses ps5-payload-sdk `dfcd88c5` (GPL-3.0-or-later) with Clang 20. It checks that every imported name exists in the toolkit's stubs. The interface facts in `selftest/console.h` were read in the [SDL port](https://github.com/ps5-payload-dev/SDL) (zlib licence). No Sony SDK file was used.

`ps5-status.json` is read by the app's PS5 page. An area is "tested on hardware" or "partly tested on hardware" there only with a recorded console run.
