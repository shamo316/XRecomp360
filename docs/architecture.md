# XRecomp360: technical architecture

Date: 23 December 2026. Companion document: `roadmap.md`.

## 0. Summary

**Scope: any Xbox 360 game.** XRecomp360 is a general workbench. Nothing in the app is written for one game. N3: Ninety-Nine Nights is the first test case, and game-specific knowledge lives in projects and optional profiles, never in app code.

**It cannot be a one-click converter.** The app can automate the same steps for every game: read it, translate it, build it, report what is missing and organise the fixes. Whether a game then boots, draws correctly and can be finished depends on that game, and most games should be expected to need manual work. Section 4 sets out the line between the two.

**What the research changed**

1. **ReXGlue works as the engine for the app.** Release v0.15.0 has a prebuilt Apple Silicon SDK. Its command line tool has documented exit codes, takes a manifest file and prints clear phases and errors. XRecomp360 can run it as a separate process.
2. **The first test game, N3, now starts and plays on the Mac.** The N3 repository is Windows only and tied to ReXGlue v0.12.0, so XRecomp360 made a new project on 0.15.0. It draws its menus and first battle with no game fixes (`g4-picture-results.md`). Finishing a mission is untested.
3. **The Max Payne 3 PS5 repository is not self-contained.** Its build downloads a second project, `gta4-ps5`, which holds the actual PS5 runtime. That runtime is a fork of ReXGlue 0.9.0, whose internal design differs from 0.15.0.
4. **No PS5 runtime exists for ReXGlue 0.15.0 in anything inspected here.** A Linux prototype showed that 0.15.0 can be linked into one program, which a PS5 build needs (`phase-4-results.md`). XRecomp360 must show PS5 as "not implemented" until one is written and tested on hardware.
5. **The PS5 reference code is GPL-3.0, and some patches it uses are GPL-2.0-only.** Any PS5 backend derived from it must live in its own GPL-3.0 repository, separate from the app.
6. **ReXGlue has no command that exports a function or import list.** The app can build one from generated files and a log, plus one small helper program. Section 6 explains how.

**How to read the evidence labels**

| Label | Meaning |
|---|---|
| **[Run]** | I ran it and saw the result. Unless stated, that was on Linux x86-64 with the official v0.15.0 package and a synthetic executable I made, never a game. |
| **[Mac]** | Checked on the project Mac in Phase 1. |
| **[Source]** | Read in the code, docs, presets or CI at the commits in section 1. Not run. |
| **[Unverified]** | Reasoned, not confirmed. Section 12 lists what the Mac must check. |

## 1. Sources inspected

| Project | Commit | Licence |
|---|---|---|
| [ReXGlue SDK](https://github.com/rexglue/rexglue-sdk) v0.15.0 | `0a5135fadf3befbf7782a7417cef68c730c5b443` | BSD-3-Clause; the `rexglue` tool is GPL-2.0-or-later |
| [N3 Recompiled](https://github.com/Tzeentchnet/N3-Ninety-Nine-Nights-Recomp) | `c285986200efacd362e3fe7c0387dde47195a485` | BSD-3-Clause |
| [Max Payne 3 PS5](https://github.com/ChaosTheory1075/mp3-ps5) 1.0.5 | `02605845e0afee32b7046f5368f918dd723c1a3b` | GPL-3.0 |
| [gta4-ps5](https://github.com/elripalda/gta4-ps5), used by Max Payne 3 | `85fb601a7c10133c43f87ca248d8cdbea8fa4cfe` | GPL-3.0, with BSD ReXGlue code inside |
| [ps5-plume-triangle](https://github.com/Nazky/ps5-plume-triangle), used by Max Payne 3 | `d54d9adb084bc038023ec4d8bbd8a4ba23f5880d` | No licence file at the root; many tooling files carry GPL-3.0-or-later headers |
| [crackdown-xbox360-recompiled](https://github.com/saulob/crackdown-xbox360-recompiled), patches used by Max Payne 3 | pinned by it to `33ab1b632e38cb5c1c39a3d56c479537b9e0d185` | GPL-2.0-only |
| [ps5-payload-sdk](https://github.com/ps5-payload-dev/sdk) | `dfcd88c5b30c6afd60a8ee771e46fef23e6a6aa0` | GPL-3.0-or-later, with BSD FreeBSD headers |

All three repositories named in the project brief exist and were readable.

## 2. How ReXGlue works

### 2.1 From Xbox 360 executable to C++

`rexglue codegen <manifest>` loads the XEX, analyses it and writes C++. The phases it prints are Register, Scan, Discover, GapFill, Merge, Validate and Write. **[Run]**

1. **Register** adds known starts: the entry point, import thunks, compiler helper functions, `[functions]` hints and the `.pdata` exception table, which also gives sizes.
2. **Scan and Discover** decode the code and follow calls until no new function appears. They also look for C++ virtual tables.
3. **GapFill** creates functions for code that nothing has claimed.
4. **Merge** resolves jumps and settles function boundaries.
5. **Validate** checks that every call lands in a function. If one does not, nothing is written and the exit code is 1.
6. **Write** turns each PowerPC instruction into C++ that works on a `ctx` register structure and a `base` memory pointer.

Actual output from the synthetic executable **[Run]**:

```cpp
DEFINE_REX_FUNC(xstart) {
	REX_FUNC_PROLOGUE();
	// nop
	// bl 0x82001014
	ctx.lr = 0x82001008;
	sub_82001014(ctx, base);
	// bl 0x82001020
	ctx.lr = 0x8200100C;
	__imp__DbgPrint(ctx, base);
	// blr
	return;
}
```

A failed analysis prints this **[Run]**:

```
=== ANALYSIS ERRORS ===
UnresolvedCall (1):
  0x82001600 from 0x82001000: bl 0x82001600 from 0x82001000 has a target in no function
Total: 1 errors
Analysis failed for 'default'
Failed: Validation failed: 1 unresolved calls, 0 millicode errors (after 0.0s)
```

`--force` writes the code anyway, puts `REXCPU_FATAL("Unresolved call …")` at the bad call and **exits 0** **[Run]**. The app must therefore never treat exit 0 from a forced run as a clean result.

The first address in that error is the missing target. The second is the call site.

### 2.2 The manifest

`rexglue init` creates `CMakeLists.txt`, `CMakePresets.json`, `<name>_manifest.toml`, `src/main.cpp` and `src/<name>_hooks.cpp` **[Run]**. The manifest it wrote for a game folder outside the project:

```toml
[project]
name = "ext"
sdk_version = "0.15.0"
game_root = "../gr"
hook_sources = ["src"]

[entrypoint]
file_path = "../gr/default.xex"
out_directory_path = "generated/default"
includes = []
```

- It **references** the game folder and copies nothing into the project. The executable's checksum was the same before and after codegen **[Run]**.
- `game_root` can be a folder, an STFS or SVOD package, or a GDFX disc image **[Source]**.
- A project name must start with a letter and contain only letters, digits and `_` **[Source]**. The app therefore keeps a free-text display name, such as "N3 - Ninety-Nine Nights", apart from the ReXGlue name, such as `n3`.
- Other tables: `[[modules]]`, `[variant.*]`, `[functions]`, `[[switch_tables]]`, `[[midasm_hook]]`, `[[invalid_instructions]]`, `[mmio]`, `[shim]` and `[vector_math]` **[Source]**.

### 2.3 Hooks

Each generated function has a real body named `__imp__<name>` and a weak public symbol `<name>`. A strong definition in your own code replaces it at link time. The macros are in `rex/ppc/hook.h` **[Source]**:

- `REX_HOOK`: replace a guest function with a typed C++ function.
- `REX_HOOK_RAW`: replace it with direct access to registers and memory.
- `REX_DETOUR`: wrap it and still call the original.
- `REX_STUB`, `REX_STUB_LOG` and `REX_STUB_RETURN`: replace it with nothing, a log line or a fixed value.
- `[[midasm_hook]]` in the manifest: call C++ at one instruction inside a function.

Hook files must be in an OBJECT library, because a static archive silently drops the symbols. The generated CMake file already does this. Generated files must never be edited, because each run rewrites them.

### 2.4 Kernel imports and XAM

An import becomes a call to a host function such as `__imp__DbgPrint` **[Run]**. The implementations are C++ in `src/kernel/xboxkrnl`, `src/xam` and `src/kernel/xbdm` **[Source]**. XAM covers profiles, content packages, input, on-screen UI, networking, achievements and notifications.

**A listed export is not necessarily an implemented one.** The export tables name about 922 kernel, 1,735 XAM and 255 XBDM entries, and the source has about 2,070 uses of a stub macro. These are text-search counts. Many XAM entries forward to real code in another library, so the counts do not give a ratio of missing functions. XBDM bodies only log or return fixed values.

The public `GetExports` API gives ordinal, name, type and address, but **no stub flag**. The app must show "exported by the SDK" and "known to work" as two different facts.

### 2.5 Memory

The runtime reserves the console's full 4 GiB address space at one host address and maps physical memory above it. A guest pointer becomes `base + address`, with byte order swapped on access. Graphics and audio registers sit in special ranges that are trapped and handled in code **[Source]**.

Apple Silicon uses 16 KiB pages, not 4 KiB. The SDK handles this by adding `0x1000` to addresses at or above `0xE0000000` inside the recompiled code. This is chosen when the SDK is built, and a mismatch fails at load **[Source]**. Generated binaries are therefore tied to the host SDK they were compiled against.

### 2.6 Graphics

The game's graphics code is recompiled like everything else. It writes command packets for the Xbox 360 GPU, called Xenos. The runtime reads those packets, translates Xenos shaders and draws with a host API **[Source]**. The drivers are:

- **D3D12**: Windows only, and the default there.
- **Vulkan**: the default elsewhere. On macOS it runs on MoltenVK, which translates Vulkan to Metal. There is no native Metal driver.
- **Null**: processes commands and draws nothing.

The null driver still needs a window. With no display, the test program loaded all modules and then stopped with "the app needs a window" **[Run]**.

### 2.7 Assets and extra executable modules

- Game files are reached through a virtual file system as `game:` and `d:`. The runtime setting is `title.game_root`.
- A game folder is read-only unless `title.game_writable` is turned on, and its default is `false` **[Source]**. XRecomp360 must never turn it on.
- Extra guest DLLs are `[[modules]]` entries, found with `rexglue init --scan-dll`. Each is recompiled as its own shared library and matched by guest path when the game loads it.

### 2.8 Build

The generated project configures and builds with CMake presets. On Linux I took the synthetic executable all the way to a linked program using only the prebuilt SDK package and `CMAKE_PREFIX_PATH` **[Run]**. Two details matter to the app:

- The build runs codegen again as its first step, and prints `1 module(s) up to date` when nothing changed.
- Ninja prints `[3/9] Building …`. That is a real step count and can be shown. It may stop short of the total: a successful Mac build ended at `[8/9]` **[Mac]**. Only the exit code says a build finished. ReXGlue codegen prints phases and no percentage.

ReXGlue calls itself early software whose API changes between releases. Every project must pin its SDK version and commit.

## 3. What works on macOS

| Component | State on Apple Silicon | Evidence |
|---|---|---|
| `rexglue` tool and SDK package | **Works.** The v0.15.0 package runs, creates a project and configures it with CMake, without the Vulkan SDK | **[Mac]** |
| SDK built from source | **Works.** Configure took 24 s, and building and installing all three configurations took 3 min 1 s, with 9 linker warnings. The SDK's own tests were not run. Needs Xcode 26+, CMake, Ninja and LunarG Vulkan SDK 1.4.328+ | **[Mac]** |
| macOS test coverage | Release CI builds macOS with tests off. Pull request tests run on Linux only | **[Source]** |
| Intel Macs | Not supported, decided on 24 December 2026. ReXGlue has no release package for them either | **[Run]** |
| Codegen, build and link of the synthetic executable | **Works** with the prebuilt package and gives an arm64 program. The bad file fails with the same error block as in 2.1. The executable's checksum did not change | **[Mac]** |
| Codegen, build and link of a real game | Not tried yet | **[Unverified]** |
| Game rendering | Vulkan through MoltenVK, with fallbacks for missing geometry shaders | **[Source]** |
| N3 repository, full game | **Not supported.** Its CMake file stops with a "Windows-only" error. Our own N3 project on 0.15.0 does run | **[Source]**, **[Mac]** |
| N3 portable tools | The importer and native modules build on Apple Silicon in its CI with `N3_BUILD_GAME=OFF` | **[Source]** |
| PS5 toolchain used by Max Payne 3 | Requires Linux x86-64. An x86-64 Ubuntu in a virtual machine on this Mac runs its compiler and builds its C++ library. The packaging was not tried | **[Source]**, **[Mac]** |
| `ps5-payload-sdk` alone | Its README says macOS works | **[Source]** |

**The project Mac** **[Mac]**: Apple silicon, 16 GB RAM, macOS 27.3, Xcode 27.3, Swift 6.4.4, Apple clang 21, CMake 4.5.2, Ninja 1.13.2 and Vulkan SDK 1.4.363.1. ReXGlue source is cloned in `ThirdParty/rexglue-sdk` and uses 5.2 GB with submodules and build output.

**Recommendation:** use the prebuilt SDK first and offer a source build as the second option. Details the app must handle **[Mac]**:

- **Checksum:** the package's SHA-256 is `19bb730bb1c5a29f0b58be37d08a9d53b071932e781481bef80ce54f11a05365`, confirmed on the Mac. Check it before unpacking.
- **CMake path:** plain `cmake --preset mac-arm64` cannot find an unpacked package. A source build registers itself in `~/.cmake/packages/rexglue`, so a plain configure can then silently use that SDK instead. The app must pass `-DCMAKE_PREFIX_PATH=<sdk folder>` every time it configures, then confirm the SDK path in the `Found ReXGlue SDK` line.
- **Gatekeeper:** the tool has only an ad-hoc signature, not a Developer ID. It ran after a `curl` download, which adds no quarantine mark. A copy downloaded in a browser would probably be blocked, which is not tested. If macOS blocks it, the app explains this and sends the user to System Settings. It does not remove the mark itself.

## 4. Supporting any game

### 4.1 What is the same for every game and what is not

| Step | For any game | Work that differs per game |
|---|---|---|
| Open the game | Folder, STFS or SVOD package, or GDFX disc image. The SDK reads both XEX1 and XEX2 executables | The files must be a legal copy the SDK can read. Original Xbox (XBE) games are not covered |
| Analyse and translate | Same command and phases | Some games need hints: missed function starts, jump tables, `setjmp` addresses, exception handlers |
| Extra DLL modules | Found with `--scan-dll` | DLLs loaded in unusual ways need manual entries |
| Build | Same CMake presets | Unsupported instructions or unresolved calls need a fix |
| Kernel and XAM calls | One shared implementation in the SDK | A game may use a call that is missing, stubbed or subtly wrong |
| Graphics | One shared Xenos renderer | Visual errors, slow scenes and GPU memory tricks |
| Sound, input, saves | Shared drivers | Timing and format problems |
| Online services | None. The original servers are not provided | Online-only features need replacement or removal |
| Frame rate, resolution, menus | None | Always custom hooks |
| PS5 | A shared runtime, once one exists | Performance and memory work, then hardware testing |

The left column is **[Source]**, except for translating and building, which were also **[Run]** and **[Mac]** with a synthetic file. No real game has been run through the app or this SDK version in this project yet, so there is no success rate to quote.

### 4.2 Different releases of one game

ReXGlue can hold several releases of a game in one project, as **variants**. It identifies them by a digest of the code, not by media ID, because the media ID can differ between discs with the same code. Hints and hook addresses belong to one variant. A title update changes the code too: the SDK looks for the patch file beside the executable **[Source]**.

So a project is one game with one or more variants. Function records, notes and test results are stored per variant and module, and a hint is never applied to a different release.

### 4.3 Game profiles

A profile is an optional small text file that carries what people have learned about one game release:

- title ID, executable SHA-256 and, when known, section digest;
- analysis hints in ReXGlue's manifest format;
- names of functions, known problems and links;
- the source, author and licence of every entry, and the SDK version it was tested with.

A profile never contains game code, assets or keys. The app applies a profile only when the executable matches exactly, shows the user what it will change, and works fully without one. Users can export a profile from their project, which is how work on one game helps the next person.

### 4.4 What one game teaches the next

Kernel, XAM and graphics findings are shared across projects because the SDK implementation is shared. If a test of a console function passed in one project, other projects show the name of that project beside it. It is a hint only. It never marks the import as Tested in the new project.

### 4.5 First test case: N3

N3 is useful because public research exists. It gets no special treatment in the app.

- **Known executable:** USA/Europe 0.0.0.3, title ID `4D5307DB`, media ID `5D48689C`, 6,270,976 bytes, SHA-256 `0fe8973b6ff45d3f8bd03a51a8c0d8cdf278b3d43e793497777e075f4e94a804`.
- **Scale:** about 13,850 functions in about 87 generated files.
- **SDK used by the N3 repository:** v0.12.0 at `80d48f47ea2e68a5edcc8aec8ba758d8de07fefe`, plus five local patches.
- **Status its authors report:** opening mission, next cutscene and save/load worked on an earlier runtime. On v0.12.0 only the attract sequence is confirmed. The full game is not validated.
- **Hints it needs:** functions `0x8253F950`, `0x82588FF8`, `0x8253ED08` and `0x8215B150`, and two mid-function hooks for the text language.
- **Unknown on ARM:** one audio callback at `0x8253A590` needed an x86-specific floating-point fix.

**Approach:** create a normal project on ReXGlue 0.15.0 and turn the BSD-licensed hints into the first game profile. Bring hooks over one at a time, each with its own test. Do not try to build the N3 repository on the Mac. ReXGlue 0.15.0 finds all four functions without the hints **[Mac]**. The two hooks are listed in the profile as a known problem and are not added, because they need code of their own.

A second, unrelated game must be tested before the app is called general. One success could hide assumptions that only fit N3.

## 5. The PS5 reference

### 5.1 What Max Payne 3 PS5 is made of

Its build downloads `gta4-ps5` at whatever its latest commit is that day, adds 15 patches from the Crackdown project, applies large Python patch scripts, runs codegen twice and links with the PS5 toolchain. It targets Ubuntu 24.04 on x86-64. Because the framework commit is not pinned, the same version can build differently later.

### 5.2 PC runtime compared with PS5 runtime

| Area | PC runtime | PS5 changes in the reference |
|---|---|---|
| Program shape | Executable plus shared libraries | One static program with the graphics code linked in |
| CPU | Baseline x86-64 or ARM | Built for Zen 2 (`-march=znver2`), emulated thread-local storage |
| Guest memory | Ordinary shared memory | PS5 direct memory, because ordinary memory is limited to about 400 MB |
| Threads | Standard POSIX or Windows | Stacks in direct memory, different signals, no robust mutexes |
| Fibers | System context switching | Hand-written x86-64 switch |
| Timing | System clock | CPU timestamp counter with a PS5 system call |
| Graphics | Vulkan or D3D12 driver and a window | RADV (an open AMD Vulkan driver) linked in, drawing straight to the display |
| Audio | SDL | `sceAudioOut` |
| Controller | SDL | `scePad`, with light bar, triggers and vibration |
| Files | User-selected folder | `/app0`; large installs use a separate payload, because writes from the app are throttled |
| Saves | User data folder | Inside the app folder |
| Lifecycle | Normal exit | Hides the splash screen, skips teardown, restarts through a system service |
| Game-specific | None | Menus, HD textures, anti-aliasing and performance hooks |

All of this is **[Source]**. None of it was run.

### 5.3 Its packaging step

The final step makes a **fake-signed executable** (FSELF) in an app folder. It only runs on a console that is already jailbroken. **It is not a PKG file.** The step relies on prebuilt binaries in the toolchain repository, including a `libc.prx` system library.

The project rules say "Do not bypass package signatures, DRM or security mechanisms." Fake signing sits close to that line. The first plan was that XRecomp360 would not implement, bundle or automate it. **Decided on 23 December 2026: fake-signed builds are allowed**, so that a game runs on a jailbroken PS5. The first test console is on 13.60. Phase 5 designs how the app does this, and the app now runs the scripts of the separate GPL-3.0 folder for it: unpack, build, pack. The app itself contains no signing or packing code (`phase-5-results.md`).

### 5.4 What can be reused

This is an engineering reading of the licence files, not legal advice.

| Code | Reuse |
|---|---|
| ReXGlue SDK libraries | Yes, with the BSD notice |
| `rexglue` tool | Run it as a separate program. Do not link its GPL code into the app |
| N3 hints and hooks | Yes, with the BSD notice. Never its game-derived content |
| `mp3-ps5` and `gta4-ps5` PS5 changes | Only in a GPL-3.0 project |
| Crackdown patches | **Avoid.** GPL-2.0-only and GPL-3.0 terms conflict when combined and distributed |
| `ps5-plume-triangle` | Do not copy. Some files are marked GPL-3.0-or-later, others have no clear licence |
| Game code generated from an XEX | Private to the user. Never publish it |
| Game assets, Sony SDK files and system libraries | Never |

ReXGlue's contribution page also refuses AI-generated code, issues and pull requests. Any fix we need stays as a local, documented patch, unless a person writes the upstream contribution.

### 5.5 Choosing a PS5 base

| Option | Gain | Cost |
|---|---|---|
| **A. Write the PS5 parts for ReXGlue 0.15.0** (chosen) | One runtime for Mac and PS5. N3 already runs on it. One static program works on Linux **[Run]** | Three drivers and about eight platform files to write. Never shown on a console |
| B. Use the `gta4-ps5` 0.9.0 framework for PS5 | Its memory, threads, sound and controller code is reported to work | Two runtimes and two hook styles. N3 would need moving backwards. Its PS5 build only draws GTA IV, so other games also need the Max Payne 3 changes, partly under a licence we avoid |

The comparison is in `ps5-differences.md` and the evidence in `phase-4-results.md`. **Option A was chosen on 24 December 2026.**

## 6. Application architecture

### 6.1 Overview

```
SwiftUI views ── view models (@MainActor, @Observable)
                      │
                Services (actors, protocols)
   ProjectManager · Logging · ReXGlue · BuildSystem
   GameAnalyzer · Compatibility · Runtime · PS5Builder
        │                    │
   SQLite files        ProcessRunner ── rexglue, cmake, ninja, git, helper
```

**Principles**

- Views never touch files, processes or the database.
- Every external tool runs as a separate process. This keeps the interface responsive and keeps GPL code out of the app.
- A value the app does not have is `nil` and is shown as "Not available yet" with the reason. It is never shown as 0.
- A section that is not built has a page that says so, with no buttons.

### 6.2 Technology choices

| Choice | Reason |
|---|---|
| macOS 14 minimum, Apple Silicon | Gives Observation and modern SwiftUI tables. Intel has no SDK package |
| Swift 6 language mode | Catches data races at compile time |
| System SQLite (`import SQLite3`) | No outside dependency for a small schema. GRDB (v7.9.0) is the fallback if the wrapper grows |
| App Sandbox off, Hardened Runtime on | The app must run CMake, compilers and SDK tools in user folders |
| TOML library from Phase 2 | Candidates are TOMLKit and swift-toml. Phase 1 needs only a small reader |

### 6.3 Source layout

The layout follows the brief. `Models` and `Services` compile as a local Swift package, `RecompStudioCore`, so they can be tested without starting the app.

```
RecompStudio/                      (repository root)
  Package.swift                    RecompStudioCore: Models + Services
  RecompStudio.xcodeproj           app target, uses the package
  RecompStudio/
    App/  Views/  ViewModels/  Models/
    Services/ ProjectManager/ ReXGlue/ GameAnalyzer/ BuildSystem/
              Compatibility/ Runtime/ PS5Builder/ Logging/
    Resources/
    SDKData/                       export lists, game profiles, licences and the source of xexinfo
  Tests/
  ThirdParty/                      git-ignored SDK checkouts
  docs/
```

### 6.4 Where data lives

| Data | Location |
|---|---|
| List of known projects, active project | `~/Library/Application Support/RecompStudio/library.sqlite` |
| App log | `~/Library/Logs/RecompStudio/` |
| Installed SDKs | `~/Library/Application Support/RecompStudio/SDKs/<version>-<commit>/` |
| Built `xexinfo` helpers | `~/Library/Application Support/RecompStudio/Helpers/<version>-<hash>/` |
| One project | A folder the user chooses, by default `~/RecompStudio Projects/<slug>/` |

Inside a project folder, using `mygame` as the ReXGlue name:

```
mygame/
  recompstudio.sqlite      metadata, history, notes, statuses
  rexglue/                 created by rexglue init in Phase 2
    mygame_manifest.toml  CMakeLists.txt  src/  generated/  out/
    config/                function hints that XRecomp360 writes
  logs/                    one file for each run
  backups/                 files as they were before a change for several releases
```

The game folder, package or disc image stays where it is and is only referenced. An imported ReXGlue project also stays in place: the project folder stores its path instead of a `rexglue/` folder.

### 6.5 Protecting original files

1. Reject a project folder that is inside the game folder, or the reverse, after resolving symbolic links.
2. Open game files for reading only.
3. Record size and SHA-256 of the main executable when chosen. For a package or disc image, record size and modification date, because hashing many gigabytes each time is too slow. Check again when the project opens and before and after every tool run, and warn if it changed.
4. Never pass `title.game_writable`.
5. Deleting a project removes it from the list. Files are only moved to the Trash after a separate confirmation, and never the game folder or an imported project.

### 6.6 Running tools

`ProcessRunner` is an actor around Foundation `Process`. It takes an executable URL, an argument array, a folder and an environment. It never builds a shell string.

- Output arrives as an asynchronous stream of lines, tagged stdout or stderr. `rexglue` writes its normal log to **stderr** **[Run]**, so stderr is not shown as an error by itself. `rexglue list shim --json` puts clean JSON on stdout and its banner on stderr, so the two streams must stay separate **[Run]**.
- Each run saves the exact command, folder, start and end time, exit code, SDK version and commit, and a full log file.
- The UI shows the current operation and elapsed time. It shows a count only when the tool prints one, such as Ninja's `[3/9]`.
- Cancel sends an interrupt, then terminate after 5 seconds, then kill after 5 more. It must reach child compilers too, so the group behaviour needs a test on the Mac.
- Apps opened from Finder do not see Homebrew's `PATH`. The tool finder checks `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` and a path set by the user.
- Output is batched to the screen about ten times a second, with a limited number of lines in memory. The file keeps everything.

### 6.7 Reading ReXGlue's results

| Information | Source | Confidence |
|---|---|---|
| Title ID, media ID, version | Key and value lines in codegen output | Observed |
| Phase and result | `phase`, `start`, `done` and `Codegen summary` lines, exit code | Observed |
| Function address and name | `kPPCFuncMappings` in `<name>_init.cpp` | Observed. Imports appear with an `__imp__` prefix |
| Generated file and lines of a function | The body in `<name>_recomp.N.cpp`. `codegen.partition.json` gives codegen's own function count, and the app refuses a list that does not match it | Observed |
| Calls and imports used by a function | Generated body in `<name>_recomp.N.cpp` | Observed |
| Size of a function | Counted from the instruction comments in its body. The debug log is not needed | Observed |
| Unresolved calls | The `ANALYSIS ERRORS` block | Observed |
| Generated code size | Sizes of the files listed in `codegen.stamp` | Observed |
| Sections, all imports by library and ordinal, exports | The `xexinfo` helper | Observed |

`xexinfo` is a small C++ program linked to the BSD SDK libraries. The app carries its source and builds it once for each SDK, because the libraries have no stable interface. It uses their public XEX and export headers and prints JSON. The SDK's own loader reads the executable, so XRecomp360 contains no decryption code.

Parsers are versioned by SDK version. An unknown format gives "could not read this output" and keeps the raw log. It never gives a guess.

### 6.8 Function status rules

| Status | What must be true |
|---|---|
| Discovered | The address is in codegen's function map |
| Analyzed | Validation finished with no error for the function |
| Generated | Its body exists in a generated file |
| Needs implementation | It contains an unresolved call or an instruction without a translation, or calls a console function that is a stub or missing in the SDK. An own implementation, or a hook that does not run the original, removes this |
| Implemented | A hook for its name exists in the hook sources |
| Compiled | The last build succeeded after its file, and its hook, were written |
| Tested | The latest recorded evidence for exactly this code passed: date, build, method and result. Evidence for earlier code stays visible and does not count |
| Failed | A compile error or failed test points to it. Runtime failures follow when the app can start a game |

**Compiled never becomes Tested by itself.** The table shows both, and Compiled carries the note "builds, behaviour not checked". Notes and evidence are keyed by variant, module and address, so they survive a new codegen run.

### 6.9 Compatibility module

There are twelve categories: Xbox kernel, XAM, Filesystem, Memory management, Threads and synchronisation, Audio, Controller input, Graphics, GPU memory, Networking, Save data and System timing. Each has a status, supported functions, missing functions, test results, limitations and notes.

Each record keeps its source: SDK export list, codegen, test or user note. The export list says for each function whether the SDK's source has code, a stub or nothing. `tools/make_sdk_exports.py` makes it for one release, and the app says "not known" for any other. Each category starts as "Unknown", not "Supported".

### 6.10 Database

`PRAGMA user_version` holds the schema version. Each change is a migration in one transaction, with a backup copy made first. Foreign keys are on. Phase 1 uses only the first block. The full Phase 1 schema is in the roadmap.

- **Phase 1:** `project`, `source_file`, `event`
- **Phase 2:** `sdk` in the library, `run` and `diagnostic` in the project. A build is a `run` with a configuration
- **Phase 3:** `variant`, `profile`, `module`, `function`, `function_call`, `hint`, `hook`, `note`, `evidence`. Imports are part of the executable's record in `module`, and compatibility is worked out from imports, notes and evidence, so neither has a table
- **Phase 5:** `ps5_target`, `hardware_test`

## 7. Runtime and PS5 interfaces

ReXGlue 0.15.0 already has driver interfaces for the main platform differences. A PS5 backend should implement those instead of inventing another layer **[Source]**:

| Need | Existing interface or location |
|---|---|
| Graphics | `rex::gpu::IGraphicsDriver`, `IXenosGraphicsDriver` |
| Audio | `rex::apu::IAudioDriver` |
| Controller | `rex::hid::IInputDriver` |
| Display and events | `rex::ui::IUIDriver` |
| Memory, threads, fibers, faults, clock, files | No driver interface, but a shared header with one source file per system. A PS5 backend adds its own files there |
| Static linking of modules | **Works on Linux [Run].** `App::OnRegisterCoreModules`, `OnModules` and `OnRegisterModules` accept linked modules, and a build script handles the rest with no source change. The Vulkan loader and extra game DLL modules still load by name and each need a small change |

Every area, with the change it needs, is in `ps5-interfaces.md`.

The backend lives in its own GPL-3.0 repository, `recompstudio-ps5-runtime`, created in Phase 4 or later. The PS5 page reads `ps5-status.json` from the folder of that repository, which the user chooses. While there is no such file, every area is missing. The areas come from `SDKData/ps5/0.15.0.json`.

```json
{"format": 1, "sdk_version": "0.15.0", "areas": {"sound": {"status": "tested on hardware", "note": "", "tests": [
  {"date": "2027-01-31", "console": "", "system_version": "", "build": "", "passed": true, "result": ""}]}}}
```

The status is `missing`, `written`, `compiles` or `tested on hardware`. Every field of a test must be filled in. The app refuses the whole file when an area claims hardware without a passed latest test, is unknown, or belongs to another ReXGlue version. Results from Linux or a Mac are shown apart and never change an area.

## 8. PS5 Builder

Before Phase 5 this page only explains what is missing. In Phase 5 it can:

- detect a Linux x86-64 container or machine, the toolchain, compiler, linker and runtime libraries;
- run a user-approved build and capture its log;
- check the output format and record a hardware test.

A PC or Mac executable is never labelled as PS5 output. The app never writes a PKG, and never downloads console system files.

## 9. Error handling

Every error shown to the user has four parts: what failed, the exact command or file, the likely cause if known, and what to do next. Raw output is one click away. Examples:

| Failure | Message content |
|---|---|
| Missing CMake | Not found, the places searched, and the Homebrew command to copy |
| `game_root … does not resolve` | The game folder moved, with a button to choose it again |
| Validation errors | Count, list of targets and call sites, and a link to each address |
| SDK differs from the project's pin | Both versions, and a choice to keep the pin or upgrade |

## 10. External dependencies

| Dependency | Needed from | Licence | How used |
|---|---|---|---|
| Xcode 26+ | Phase 1 | Apple | Builds the app; ReXGlue 0.15.0 also needs it |
| System SQLite | Phase 1 | Public domain | Linked |
| CMake 3.25+, Ninja | Phase 2 | BSD-3-Clause, Apache-2.0 | Separate processes |
| Git | Phase 2 | GPL-2.0 | Separate process, comes with Xcode tools |
| ReXGlue SDK v0.15.0 | Phase 2 | BSD-3-Clause; tool GPL-2.0-or-later | Separate process. Games link its libraries |
| LunarG Vulkan SDK 1.4.328+ | Only for SDK source builds | Several | Build time only |
| TOML library | Not used | | The app writes its own `config` files and edits only the parts of a manifest that it knows |

## 11. Main risks

| Risk | Response |
|---|---|
| ReXGlue changes often | Pin commit per project, version the parsers, keep saved sample output as tests |
| A given game may not boot or render on MoltenVK | Each game is a research track with its own stop points. The app reports how far it got |
| Assumptions that only fit the first game | Test a second, unrelated game. Keep game names and addresses out of app code |
| PS5 needs a static program and 0.15.0 loads modules | Settled on Linux by the prototype in `tools/static-prototype` |
| The general renderer may be too slow on a PS5 | Unknown until hardware. One game needed much speed work in the reference |
| The PS5 toolkit builds a C++ library too old for 0.15.0 | Settled: LLVM 20.1.8 builds with one changed line (`RecompStudio/SDKData/ps5-setup/linux.sh`) |
| Licence mixing | Separate GPL repository, no Crackdown patches |
| 16 GB RAM with large generated files | Let the user limit build jobs, and measure real use |
| Clean compile mistaken for working code | Status rules in 6.8 |

## 12. What must be checked on the Mac

**Before Phase 2**

1. Done: the prebuilt tool runs, and `init` and `cmake --preset mac-arm64` work with the path setting in section 3.
2. Done: codegen, compile and link of the synthetic executable with the prebuilt package. `tools/make_synthetic_xex.py` in the project files creates that executable.
3. Done: ReXGlue 0.15.0 builds from source with Xcode 27.3.
4. Whether a package downloaded by the app itself gets a quarantine mark.
5. Cancelling a build stops all child compilers.
6. The synthetic program opens and closes its window cleanly with the null driver.

**First real game, N3**

7. Codegen of the N3 executable on 0.15.0: function count, errors, time and memory.
8. Whether the four function hints and two mid-function hooks are still needed.
9. Full compile time and peak memory with 16 GB RAM.
10. Boot with the null driver, then MoltenVK. Record the first failure exactly.
11. Floating-point behaviour of the audio callback on ARM.

**Before calling the app general**

12. Codegen from a package and from a disc image, not only a folder.
13. A second, unrelated game through the same steps.
14. A game with DLL modules, and one with a title update, if available.

**Before Phase 5**

15. Done: the PS5 toolchain runs in an x86-64 Linux system on this Mac, see `phase-4-results.md`. A real x86-64 Linux machine is faster.
