# Phase 5 results: PS5 work

Date: 23 December 2026, Mac time. **The first test program has run on a PS5.**

## 5.1 Toolchain detection: done

The PS5 Builder page has a section "Build Tools". It looks at the virtual machine, the Linux build system, the compiler, the homebrew toolkit, its C++ library, the Vulkan driver and the console test program. It installs, starts and builds nothing. A tool that could not be looked at says "Not checked", not "Missing".

On this Mac everything is present except the Vulkan driver. The page was drawn outside the app for `logs/ps5-tools.png`. The buttons were not clicked through in the running app. The Release build succeeds. In the full run of 126 core tests, one failed: a speed limit in `isFastForLargeLists`, with the virtual machine running. It passed when run alone.

## 5.2 Console test program: passed

Source, instructions and expected result: `../xrecomp360-ps5-runtime/README.md`. What was checked without a console:

- it compiles and links with the PS5 toolkit, and all its imported names exist in the toolkit's stubs;
- it is a FreeBSD x86-64 program that asks for console libraries;
- its logic passes five cases on the Mac against a stand-in console, four of them with a failing part;
- the toolkit's source has kernel addresses for system 13.60.

**Console run, 23 December 2026:** build `831f8d65`, system 13.60. Log: `logs/ps5-selftest-831f8d65.txt`.

- 5936 pictures confirmed and none late. That is about 60 a second.
- 18571 sound blocks played, which is 99 seconds of sound without a gap in the count.
- 16 of 16 buttons and the full range of both sticks, with no failed reading in 5395.
- It ended by its time limit. No 2 second hold of Options was recorded.

The console accepted every part, and all the colours were seen and the tones heard. **Milestone 5.2 is done.**

## 5.3 System test: passed

`RecompForgeSystem` checks memory, faults, threads, fibers, clock and files. It also runs on x86-64 Linux with stand-ins for the console's functions, which says nothing about the PS5.

**First console run, 23 December 2026:** build `9c3bda0c`, 18 checks passed and 1 failed. Log: `logs/ps5-systest-9c3bda0c.txt`.

| Part | Result on the console |
|---|---|
| Clock | The CPU counter runs at 1596.3 MHz and agrees with the system clock. A 1 ms sleep takes 1.10 ms |
| Files | 128 MB written at 140 MB/s, 4000 mixed reads right. Capital and small letters make different names, so game paths need care |
| Threads | Locks, a 16 MB stack, signals, semaphores and timed waits work |
| Fibers | An own switch works, 12 ns each |
| Direct memory | 12288 MB reported. One block can be seen at two addresses |
| Guest memory | **Failed.** Ordinary shared memory of 4.5 GB is refused: "Cannot allocate memory". Page faults and the 512 MB fill need it, so they did not run |

**Second console run, 23 December 2026:** build `8628854a`, all 30 checks passed. Log: `logs/ps5-systest-8628854a.txt`.

- **The 4.5 GB guest memory works from direct memory**, with all 9 views at base 0x400000000. The console refused to reserve an empty range first, so the Mac method of ReXGlue does not fit. Asking for a chosen free address does.
- Ordinary shared memory was accepted up to 256 MB and refused at 512 MB.
- Page protection works on this memory for one view at a time. The fault gives signal 11 and the right address, and the instruction address is at byte 224 of the signal data.
- 512 MB were filled and read back without an error.
- **Reading this memory is far too slow: 0.2 GB/s, against 14.1 GB/s for ordinary memory.** Writing is fast, 22 GB/s. The memory type 3 of the SDL port is probably meant for data that only the graphics processor reads. A game reads its memory all the time.

**Third console run, 23 December 2026:** build `53d3b479`, all 32 checks passed, with the guest memory in type 0. **Milestone 5.3 is done.** Measured on that console:

| Memory types | Write | Read | One atomic add |
|---|---|---|---|
| 0, 1, 11 to 15 | 13 to 14 GB/s | 12 to 13 GB/s | 5 ns |
| 2, 3 | 37 to 38 GB/s | 0.2 GB/s | 680 ns |
| 4 to 7 | 0.4 GB/s | 8 GB/s | 675 ns |
| 8, 9 | 0.4 GB/s | 0.2 GB/s | 675 ns |
| 10 | Not mapped, 0x8002000d | | |

With type 0 and protection 0x33, 512 MB of guest memory were written at 11.0 GB/s and read at 12.0 GB/s. Ordinary memory gave 11.7 and 13.9. Which of the fast types the graphics processor can share with the processor is a later question.

## 5.4 ReXGlue test: passed

`RecompForgeReX` (build `1afd4e4e`) is ReXGlue 0.15.0 with the PS5 changes, linked with the made-up test program of `tools/static-prototype` into one 10 MB file. It has a null graphics driver and console stand-ins for screen, sound and controller, so it shows no picture.

- The changes are in `xrecomp360-ps5-runtime/rexglue`: a patch for 16 files of ReXGlue, and new files for memory, faults, fibers, files and Japanese text.
- It compiles without errors, and all 260 names it imports exist in the toolkit's stubs, except one optional name (`__cxa_thread_atexit_impl`).
- **On x86-64 Linux the same program passes 18 of 18 checks** with the PS5 files for memory, fibers, files and text and 16 KB pages. The PS5 code for faults, threads and the clock can only run on the console. This run says nothing about the PS5.
- Not written or limited: disc images over 256 MB cannot be opened, thread priorities are stored and not applied, a restart of the program is refused, and SDL and the Vulkan driver are left out.

**First console run, 23 December 2026:** build `1afd4e4e`. Log: `logs/ps5-rexglue-1afd4e4e.txt`. C++ exceptions, Japanese text, 1 GB of ordinary memory and ReXGlue's clock work on the console. Then it crashed when it made its first ReXGlue thread, so the recompiled program did not run. Two causes, both fixed in build `f0caba77`:

| Seen | Cause | Change |
|---|---|---|
| Crash at the first thread | Clang takes memory from `new` to be aligned to 32 bytes on the PS5. ReXGlue's own `new` gives 16 | Compiled with `-faligned-new=16` |
| A thread variable was not destroyed | The toolkit frees a thread's variables before C++ runs their destructors | `src/thread_variables_ps5.cpp` replaces that part of the toolkit |

Build `f0caba77` passes 20 of 20 checks on Linux, which cannot show either fault.

**Second console run, 23 December 2026:** build `f0caba77`, all 20 checks passed. **Milestone 5.4 is done.**

- The made-up Xbox 360 program, recompiled with ReXGlue 0.15.0, loaded, ran its two threads with the right sum (500500), read the console language and ended by itself. ReXGlue shut down with code 0.
- Guest memory was mapped at 0x400000000, with the physical views at 0x500000000.
- Pausing and stopping threads from outside, fibers with exceptions, and page faults with their direction all work.
- Not shown by this: any picture, sound or controller through ReXGlue, a large game file, a real game, or long play.

## What 5.5 still needs

| Need | State |
|---|---|
| A game that passed G5 on the Mac | N3 is closest: G3 and G4 passed, G5 started. Open: finish a mission, load a save |
| Graphics driver | Runs on the console and is connected to ReXGlue. See the next sections |
| Sound and controller for ReXGlue | Written, passed on Linux with a simulated console. See "Sound, controller and large files" |
| Large game files | Missing. Disc images over 256 MB cannot be opened |

## The graphics driver

Built on 24 December 2026. It is RADV, the open AMD Vulkan driver, from [PS5_Mesa](https://github.com/mihawk-99/PS5_Mesa) `25771336`, compiled with our own toolkit. Code and build steps are in `xrecomp360-ps5-runtime/graphics`.

- PS5_Mesa expects its author's toolkit. Three small headers and two functions of our own replace it. Their values come from PS5_Vulkan, PS5_Mesa and our console test.
- The author's notes name systems 12.02 and 13.40. **13.60 is an open question.**
- The driver's shader cache is off, so shaders compile again at every start.

`RecompForgeGraphics` (build `0ff0e8bf`) starts the driver, lets the graphics processor fill 4 MB, draws a triangle in memory and checks its pixels, and then shows a turning triangle for 20 seconds.

| Where | Result |
|---|---|
| Linux, software renderer from the same source | 9 of 9 checks passed. No screen part |
| Linux, PS5 driver on its own model of the console | Starts, compiles the shaders, opens the screen and shows pictures. The model draws nothing, so the 5 checks of drawn memory fail there, as expected |
| PS5, system 13.60, started by websrv | **Failed on 24 December 2026.** Shared memory was fine, but the console's graphics library refused to start: `sceAgcInit` gave 0x8a6c002f with "FS Table offset has shifted". Log: `docs/logs/ps5-graphics-0ff0e8bf.txt` |
| PS5, system 13.60, as an installed app | **14 of 14 passed on 24 December 2026**, build `091c470f`. The driver started, the graphics processor filled 4 MB correctly, the triangle matched, and 1202 pictures were shown at 1920 x 1080, 60.1 a second. The triangle was seen on the TV. Log: `docs/logs/ps5-graphics-091c470f.txt` |

**Why it became an app.** The [RUFFLE5](https://github.com/TheUnwelcomed/RUFFLE5) notes record the same error for a program started by websrv, and a working `sceAgcInit` from an installed app. The same happened here: the web page start failed and the installed app worked. Why the library refuses is not proven.

`PPSA99871` is the same test as an app: `eboot.bin` (fake-signed), `sce_sys/param.json`, an icon, and `sce_module/libc.prx`. That module and the converter are built from source in PS5_Vulkan (GPL-3.0-or-later) and hold no Sony file; the module matches the author's published checksum. An app may not make system calls of its own, so `graphics/src/app_ps5.c` replaces a few toolkit functions and brings its own memory allocator (tested on Linux with 6 threads). The app writes `test.log` in its own folder and shows its result as a message on the screen. A tile needs a tool on the console that registers folders in `/data/homebrew`, such as ShadowMountPlus.

## ReXGlue connected to the graphics driver

Built on 24 December 2026, build `32fb77e5`. **26 of 27 checks passed on the console the same day.** `PPSA99872` ("RecompForge picture test") is the ReXGlue test as an installed app, with ReXGlue's Vulkan code and the driver linked in.

- The made-up Xbox 360 program now paints 600 pictures of 1280 x 720 with the processor and hands each one to the console's screen function (`VdSwap`). ReXGlue's graphics code reads the command, takes the picture from guest memory and shows it. **No Xbox 360 shader and no guest drawing is involved yet.**
- The test compares all 921,600 points of the last picture with what the program painted. It also lists a folder and writes a file, because apps are known to be limited there.
- ReXGlue got a full-screen output without a window (`VK_KHR_display`), in the local patch.

| Where | Result |
|---|---|
| Linux, software renderer | 27 of 27 passed, every point right. No screen part |
| Linux, PS5 driver on its own model of the console | 26 of 27. ReXGlue starts the driver, opens the 1080p screen output and shows 600 pictures. The model draws nothing, so the check of the points fails there, as expected |
| PS5, system 13.60, as an installed app | **26 of 27 passed on 24 December 2026.** All 921,600 points were right, 600 pictures at 53.9 a second (the program waits 15 ms after each). It was seen on the TV and looked smooth. **Failed:** listing the folder `/app0/game` gave "Invalid argument". Log: `docs/logs/ps5-rexglue-32fb77e5.txt` |

The Linux test needs `tests/retry_new_code.c`: under Rosetta the software renderer's freshly written code sometimes faults at its first use. This has nothing to do with the PS5.

### Drawing with Xbox 360 shaders

Build `61ff91fd`, 24 December 2026. **All 29 checks passed on the console the same day**, and everything was seen on the TV as described. Log: `logs/ps5-rexglue-61ff91fd.txt`.

- After 120 painted pictures the test program lets the graphics processor draw 600 more, in the way games do: command lists, vertex and pixel shaders in Xbox 360 code, a texture, a triangle that moves with a shader constant, a bar with an index list that the depth test hides behind the triangle, and a copy from the EDRAM into the picture. All of it was written for this test (`rexglue/tools/xenos_picture.py`).
- The test computes the last picture itself and compares 917,988 points. The points on the triangle's edges are left out.
- Folders are now read with a lower call and several sizes (`graphics/src/folders_ps5.c`), tested on Linux with a pretended console. The console's log shows why the usual way failed: `/app0` and `/app0/game` refuse to be read in pieces of 512, 4,096 or 16,384 bytes (error 0x80020016) and accept 65,536, which is their block size. `/download0` accepts every size.

| Where | Result |
|---|---|
| Linux, software renderer | 29 of 29 passed, every compared point right |
| Linux, PS5 driver on its own model of the console | 27 of 29. All shaders compile. The two checks of points fail, as expected, because the model draws nothing. This was the build before the folder change |

| PS5, system 13.60, as an installed app | **29 of 29 passed.** All 917,988 compared points were right, 600 drawn pictures at 66.0 a second. The program waits about 15 ms after each picture, so this is not a measure of the console's speed |

Not covered: blending, multisampling, other texture formats, more than one colour target, tessellation and memory export.

### Sound, controller and large files

Build `8e222899`, 24 December 2026. **All 33 checks passed on the console the same day.** The tones were heard on the correct sides, and the stick and the vibration worked. Log: `logs/ps5-rexglue-8e222899.txt`. On Linux 33 of 33 checks passed, with `rexglue/tests/fake_console.c` in place of the console's sound and pad functions.

- **Sound** (`rexglue/app/console_drivers.cpp`): ReXGlue mixes to stereo, and one thread hands blocks of 256 samples at 48 kHz to `sceAudioOut`. No surround sound yet.
- **Controller**: up to four signed-in users, all buttons, sticks, triggers and both motors. The pad has no Back button, so pressing the touch pad takes that place. The motor calls follow the zlib-licensed SDL port and worked.
- **Large files**: a file in a normal folder is read in pieces, so its size does not matter. The test reads 4 bytes at 1, 256 and 299 MB of a 300 MB file. Only disc images and packages are loaded as a whole, up to 256 MB. **So a game has to be unpacked from its disc image into the app's `game` folder.** The PS5 Builder page does that.
- The test program plays a tone on the left, right and both sides, and then lets the pad move the triangle for up to 3600 pictures.

## First real game: N3

N3 passed the Mac check on 24 December 2026: a mission was finished and the save was there after a restart, with lag in big battles. The first PS5 build is `5665f244`, app `PPSA99873`. **It ran on the console on 24 December 2026: the first mission was finished, and the save loaded after a restart.** Log of the second start: `logs/ps5-n3-5665f244.txt`, 30 frames a second.

- `rexglue/build-game.sh` builds a ReXGlue project into an app folder. `rexglue/app/game_main.cpp` starts the game and writes `game.log` with ReXGlue's messages, and every 30 seconds the free memory. The game's files were unpacked with `rexglue vfs dump`. The folder `$SystemUpdate` is left out.
- The output holds game files and is never published.
- One fault in ReXGlue 0.15.0 was found and patched: the flat copy of a 3D texture is made without `VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT`, although a signed view with another format is made of it. The debug build of the driver stops there.
- The main loop is held at 30 passes a second, because the game's speed follows its frame rate.

| Where | Result |
|---|---|
| Linux, software renderer | Start film, title, menu and character screen drawn correctly, 4.5 minutes without a crash. Slow, 3 to 30 frames a second |
| Linux, PS5 driver on its own model of the console | A run of 230 seconds that follows the button script for a first battle, 30 frames a second, no crash. The model draws nothing, so this checks the shader compiler and the commands, not the picture |
| PS5, `5665f244` | First mission finished, save loaded after a restart, 30 frames a second |

| PS5, `47890869` | 28 minutes, played without a problem. 30 frames a second, the lowest 5 seconds at 25.9. 375 MB of the app's own memory free, 37 threads on the new stacks, none refused. Log: `logs/ps5-n3-47890869.txt` |

What the first run showed, and what build `47890869` changes:

- **Memory.** The app's own 403 MB were down to 8 MB after a minute, and two game threads could not start. ReXGlue asks for 16 MB of stack for each game thread, and the console takes stacks from that memory. `graphics/src/threads_ps5.c` now takes them from the memory shared with graphics, which had 7 GB free. When the console refuses such a stack, the thread gets an ordinary one, and the log counts it.
- **Start.** The 120 stored shaders took 8 seconds and the 210 pipelines 12. The app's memory allocator had one lock for all threads. It now has 32 parts. A million small blocks in each of 8 threads took 2470 ms before and 47 ms now on Linux. The log of `47890869` has no line about stored shaders, so whether the console now loads them faster is still open.
- **Logs.** The logs of the last four runs are kept as `game.log.1` to `game.log.4`. From version 0.6.1 they are `game1.log` to `game4.log`.

## Is a .pkg realistic?

**Probably yes.** This comes from the projects' own pages, read on 23 December 2026. No such tool was downloaded or tried here.

| Tool | What its page says |
|---|---|
| [PS5 UltraPack](https://github.com/knutwurst/ps5-ultrapack) | GPL-3.0-or-later, for macOS 26 on Apple Silicon and others. Builds fake `.pkg` files without Sony's files. Homebrew and a retail game installed and started on system 11.60 with kstuff-lite 1.13 or newer. It does not name 13.60 |
| [Packwright](https://github.com/itsmemac/Packwright) | GPL-3.0, for macOS too. Builds fake `.pkg` files. Not tested on a console by its author. Does not sign the program |
| [ps5-pkg-builder](https://github.com/khaledq84ever/ps5-pkg-builder) | Fake-signs a small homebrew program with ps5-payload-sdk and packs it with Packwright. Not tested on a console. No licence stated, so do not copy it |

- Read again on 24 December 2026: UltraPack is at 3.0.0 and signs and packs by itself, Packwright is at 1.5.3 and has a command to verify a package. Neither names 13.60.
- **The tests used kstuff-ng.** [Its page](https://github.com/EchoStretch/kstuff-ng) declares support for 1.00 to 13.60 and has a method for fake packages on 12.00 to 13.60. After loading it, wait for the message "FPKG patch installed successfully" before starting a package. It names no rules for the package itself.
- Older versions are a risk for other users. [kstuff-lite 1.11](https://github.com/EchoStretch/kstuff-lite/releases) runs on 13.60, but lists fake packages only up to 11.40 and a fix for 11.60. [One guide](https://github.com/Daaboulex/playstation-tools/blob/main/docs/ps5-fpkg.md) says that builds for 12.x and 13.x were shared as tests outside GitHub. With an older one a package installs and the game does not start ([PS5Upload FAQ](https://ps5upload.phantomptr.com/faq/)).
- [PS5Upload](https://github.com/phantomptr/ps5upload) says that the latest kstuff has fake package support up to 13.60.
- Such a file installs only on a jailbroken console with that support running. It is not a Sony-signed package.
- A `.pkg` is only the wrapping. The hard part is still the game program inside, milestones 5.3 to 5.5.
- The program inside must be fake-signed and start as an app. The toolkit's sample `install_app` shows the signing step. The console test does not use it.
- A game's `.pkg` would hold that game's files. Each user makes it from their own copy and must not share it.

### First packages, 24 December 2026. **The test package installed and ran on the console the same day: 33 passed, 0 failed. The N3 package was installed and played there too.**

`xrecomp360-ps5-runtime/make-pkg.sh <app folder> <output folder>` packs an app folder with PS5 UltraPack 3.0.0 and then checks the result: UltraPack's own checks, every block's checksum, Packwright 1.5.3 as a second program, and a comparison of the unpacked files with the app folder. Both programs are in `ThirdParty/pkg-tools`, checksums as published.

| Package | Result on the Mac |
|---|---|
| Test program, build `b7833561`, `PPSA99874`, 39 MB | All checks passed. Installed and ran on the PS5 (13.60, kstuff-ng): 33 passed, 0 failed |
| N3, build `47890869`, `PPSA99875`, 5.7 GB, 81 seconds | All checks passed, 3,343 files the same. On the PS5 on 24 December 2026: it played, saved and loaded a save. No log was read |

- UltraPack normally adds a file `right.sprx` that looks like one of Sony's encrypted modules. It is left out: a line of text takes its place. The console accepts that.
- UltraPack writes the PS5's magic number and new signature data into the fake-signed program.
- UltraPack brings key material of its own for the package format. Read its origin again before the Mac app ships or downloads the tool.
- In a package `/app0` should be read-only, so the log goes to `/download0`, which is harder to reach. The test program shows its result as a message on the TV.
- The packages have other ids than the folder versions, so both can be installed. A save of the folder version is not in the package version.

## 5.6 The PS5 steps in the app, 24 December 2026

The PS5 Builder page takes the active project to a `.pkg` in three steps: **Unpack**, **Build**, **Make .pkg**. `Services/ReXGlue/PS5Builder.swift` runs them. The app itself holds no signing or packing code: it runs `rexglue vfs dump`, `rexglue/build-game.sh` and `make-pkg.sh` as separate programs, and records each run like the steps of the Recompiler page.

| Game, from its disc image to a package | Time | Result on this Mac |
|---|---|---|
| Batman: Arkham Asylum, with its two function hints, `PPSA91700`, 7.2 GB | 10 minutes | Every check passed, 2,657 files the same. Played on the PS5 the same day: good, but not smooth, and shadows glitched |
| N3, a new project without fixes, `PPSA90373`, 5.7 GB | 5 minutes | Every check passed. Not run on a console, the played package was `PPSA99875` |
| A made-up program, clicked through on the page itself | 2 minutes | Every check passed |

- Batman on Linux: start films drawn correctly with the software renderer, and a crash inside that renderer after about 90 seconds, cause not found. With the PS5 driver on its model of the console, which draws nothing, it ran 240 seconds without a crash. It was never played on the Mac.
- A new N3 project runs too fast, because the limit of 30 passes a second is code of its own: `n3-speed-limit.cpp`. The N3 profile now names this as a known problem.
- The app id is made from the project, so it stays the same, and the console finds the saves again. It can be changed.
- The Linux build system starts for a build and stops after it, also after Cancel or a failure. All games share its build folder, so ReXGlue is compiled only once.
- Found and fixed on the way: a disc can write `Default.xex` with a capital letter, and the PS5 program looked only for small letters.
- Not possible yet: several releases, DLL modules, another start file than `default.xex`, and setting up the build tools from the app.
- Tests: 135 core tests passed. In the interface tests, the analyzer test failed once, waiting for the analysis longer than its 90 seconds, and then passed three times. The cause of the one failure is not known.

### Batman: shadows and smoothness, 24 December 2026

**Shadows.** Repeated on the Mac in the first real-time scene (Intensive Treatment lobby): floor shadows were missing and characters were too dark. Same scene, one change at a time:

| Change | Light and shadows | Frames per second on an Apple silicon Mac |
|---|---|---|
| None | Wrong | 17 |
| `depth_float24_convert_in_pixel_shader` | Light better, floor shadows still missing | 11 |
| The same with `depth_float24_round` | Right | 5 |
| `direct_host_resolve` off | Wrong | 17 |
| `depth_transfer_not_equal_test` off | Wrong | 17 |
| The game's drawing in strips (MSAA tiling) off | Right | 16 |

The last one is used: `batman-arkham-asylum-fixes.cpp`, a hook written for this project. The place of the switch (0x833992D8, set in `sub_82878A70`) was known from a community patch for this disc. Edges may be rougher. Other Unreal Engine 3 games may need the same. **The cause was found later and repaired for every game: see `automatic-package.md`.** The hook stays for Batman until the repair was seen on a PS5.

**Smoothness.** The causes on the PS5 were found later, see the next section.

- The early uploads that fixed the lag of N3 make no difference for Batman (16 to 17 frames per second with and without). They were not added to the PS5 build.
- On the Mac the limit is its graphics processor and MoltenVK, which says nothing about the PS5.
- New in the PS5 build: Batman shows every picture for at least two screen refreshes (`wsi_videoout_set_flip_rate(1)`), and every game writes a line "Pictures" to `game.log` every 10 seconds: times between pictures, pictures held back for new shaders, and time spent waiting for the graphics processor.

Build `191f43df`, package `PPSA91701`, all checks passed. Linux: 100 seconds with the PS5 driver's model and 75 with the software renderer without a crash, films and menu only. Played on the PS5 the same day: light and shadows are right, slight stutter left.

### Batman: the stutter that was left, 24 December 2026

The log of that run (`logs/ps5-batman-191f43df.txt`, 14 minutes) shows a game that finishes a picture every 33 to 34 ms and never waits for the graphics processor. Two causes were found:

| Cause | How to recognize it | Evidence | Fix, for every game |
| --- | --- | --- | --- |
| ReXGlue leaves out objects whose shaders are still being made and then does not show that picture | "held back" in the "Pictures" lines of `game.log` is above 0 | 400 pictures held back in 14 minutes, up to 34 in 10 seconds | The picture waits for its shaders before it goes to the graphics processor, at most 100 ms (`gpu.vulkan.async_wait_ms`) |
| ReXGlue's timer gives the game 60.00 screen refreshes a second, a television has 59.94 | On the "Screen" lines a 30 fps game has pictures that did not stay for 2 refreshes, although "Pictures" is even | Only a model so far: about 7 uneven pictures a minute, also in places seen before. The old log could not show it | The console's own refreshes set the game's pace (`app/console_screen.cpp`) |

Only for Batman: the hook in `batman-arkham-asylum-fixes.cpp`. It is needed when light or shadows are missing in strips of the picture (Unreal Engine 3 with MSAA drawn in tiles), and its `wsi_videoout_set_flip_rate(1)` suits any game that runs at a steady 30 pictures a second.

Same scene on the Mac with an equal set of 342 shaders: 48 pictures held back without the wait, 0 with it, 197 ms waited in all, pictures look the same. In a first run, when macOS had no shaders stored and one took up to 274 ms, the limit of 100 ms was often reached and 51 were still held back. How long the PS5 takes per shader is not known yet; the new "Shaders" lines in `game.log` tell it. `rexglue/tests/screen_blanks.cpp` checks the pace for screens of 59.94, 60 and 119.88 Hz.

Build `4dd83c18`, package `PPSA91702` ("test 3"): 36 checks passed, 0 failed, 2,657 files the same. Linux with the PS5 parts, films and menu only: 80 seconds with the software renderer and 60 with the PS5 driver's model, no crash. There the 59.94 Hz pace gave an even 30 pictures a second; a timer stood in for the television. **Played on the PS5 the same day: it runs without problems, and the stutter is gone.** No log of that run was read, so it does not show how much each of the two fixes helped.
