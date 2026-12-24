# Phase 4 results: PS5 research

Date: 24 December 2026. All six milestones of the roadmap. Sections up to the choice for 4.5 were done on Linux x86-64 with ReXGlue 0.15.0 (`0a5135fa`). **No PS5 program was made, nothing was signed, and no console or real game was used.**

**ReXGlue 0.15.0 works as one program.** That was the main doubt about building the PS5 version on it. I recommend option A: write the PS5 parts for ReXGlue 0.15.0, the version that already runs N3 on the Mac.

## What was tested

The test program is made up and holds no game data. It prints a line, starts a second Xbox thread that adds 1 to 1000, waits for it, asks for the console language and stops.

| Build | Result |
|---|---|
| Normal ReXGlue, with its separate libraries | Sum 500500, language 1 |
| One program, example drivers, no graphics | Same output. No ReXGlue library file is opened |
| One program, SDL drivers, Vulkan with a software renderer | Same output. A window surface is created. Only the Vulkan loader, its drivers and Linux window libraries are loaded |
| One program, no shared libraries, emulated thread-local storage | Same output. No library file is opened at all |

- ReXGlue's source was not edited. The build script turns its libraries into static ones and renames three functions that every module defines.
- The test title draws nothing, so this says nothing about picture quality or speed.
- None of the four builds quits by itself after the title ends. The normal build does the same.
- Files and commands: `tools/static-prototype`. A clean build from those instructions took 2 min 33 s on 4 cores and gave the same output.

## What would still load a library

| Load | Fix |
|---|---|
| Vulkan loader | Small change to start from a linked function |
| Extra game modules (DLL files) in some games | Small change to accept linked modules |

Neither change was made or tested.

## What the source comparison showed

- **ReXGlue 0.15.0 already solves several PS5 problems for the Mac:** 16 KB memory pages, no eventfd, no realtime signals, no robust mutexes and no processor affinity.
- **Most of its source passes the PS5 compiler check:** 327 of 334 runtime files, after two one-line changes. The check reads the source and makes no program. It needs a newer C++ library than the PS5 toolkit builds.
- **The older framework has no general picture code working by itself.** Its PS5 version only draws GTA IV. Max Payne 3 needed many more changes, and some come from patches whose licence we must avoid.
- **Several of those picture and sound repairs are already in 0.15.0.** Three speed improvements are not.

Details: [ps5-differences.md](ps5-differences.md) and [ps5-interfaces.md](ps5-interfaces.md).

## The choice for 4.5

**Option A was chosen on 24 December 2026.**

| | A: ReXGlue 0.15.0 | B: gta4-ps5 framework, 0.9.0 |
|---|---|---|
| N3 work so far | Kept | Generated again, and tested again, on an older version |
| One program | Proved on Linux | Reported to work on a console |
| Screen, sound, controller | Three drivers to write | Exist |
| Memory, threads, timing | About eight platform files to write | Exist, for firmware 13.60 |
| Picture for a game like N3 | Same renderer as on the Mac. Speed on a console unknown | Needs the Max Payne 3 changes, without the parts under the wrong licence |
| Upkeep | One version for Mac and PS5 | Two versions |
| Licence | PS5 part GPL-3.0 | All of the framework GPL-3.0 |

**The honest weak point of A:** nobody has shown ReXGlue 0.15.0 on a console. The first real proof comes in Phase 5, with a small test program on hardware.

## 4.4: the toolchain on the Mac

Done on 23 December 2026, Mac time, on the Apple silicon with 16 GB. **The Mac can do the PS5 compile work.** The system is an x86-64 Ubuntu 24.04.5 inside a small Linux virtual machine (Lima 2.3.1, 8 processors, 8 GB). Rosetta runs its Intel programs. Setup: `tools/ps5-check`.

| Step | Result | Time |
|---|---|---|
| Start the virtual machine the first time | Works | 14 s |
| Install Clang and lld 20.1.2 and the build packages | Works | 133 s |
| Build the one-program prototype | Works, and at most 2.5 GB of memory was in use | 504 s, of which 202 s to configure |
| Run it | `proto: worker joined, sum 500500, language 1`, as expected | |
| PS5 source check in Linux | 300 of 334 files, as expected | 158 s |
| Rebuild the toolkit's C++ library with LLVM 20.1.8 | Works after one changed line | 292 s |
| PS5 source check with that library | The same 300 files | 160 s |
| **PS5 source check on the Mac, with Apple Clang 21** | **The same 300 files** | **32 s** |

- **The changed line:** LLVM 20 expects `copy_file_range`, which FreeBSD 11 does not have, and the PS5 headers come from FreeBSD 11. `libcxx20.sh` turns that use off, and the library then copies files in its normal way.
- **The Mac check needs no Linux**, but it used headers that the Linux build had made. Linking for the PS5 was not tried on the Mac or in Linux.
- The prototype took 504 s here and 153 s on the research machine. Rosetta and the shared processors cost time, so a real Linux PC stays the faster choice.
- The test program's code was generated with the Mac version of ReXGlue and built in Linux.
- Everything is in `ThirdParty/ps5-check`, 11 GB, and nothing was installed system-wide. The virtual machine is stopped. Deleting the folder removes it all.
- Rosetta needs `/proc` before the first Intel program starts, so `debootstrap` fails. The setup uses Ubuntu's base archive instead.
- Apple says that [macOS 27 is the last release with full Rosetta support](https://developer.apple.com/news/?id=w5ngl9k2) for Mac apps. Its use for [Linux programs](https://developer.apple.com/tutorials/data/documentation/virtualization/running-intel-binaries-in-linux-vms.md) is part of macOS 27. Check this before a later macOS upgrade.

Not tried: the graphics driver build, and the reference's packaging scripts, because those sign their output. No PS5 program was linked or signed.

## 4.6: the PS5 page in the app

The PS5 Builder page lists the 18 areas of `ps5-interfaces.md`. All are missing. The Linux result is in its own section, "Tested on Other Systems", with a note that it does not count as PS5 progress. Later the page reads `ps5-status.json` from the backend's folder, and refuses a file that claims a hardware test without recording one. The format is in section 7 of `architecture.md`.

Checked by 121 core tests, two builds and pictures drawn outside the app (`logs/ps5-page.png`). `tools/uitest.sh` then clicked through the app on 23 December 2026: all 8 tests that ran passed in 6 minutes. The ninth needs a real game image and was left out. It passed in Phase 3. The test opens the PS5 page and checks its title and counts. It does not open an area or choose a backend folder. Results: `logs/uitest.log`, `logs/screenshots`.
