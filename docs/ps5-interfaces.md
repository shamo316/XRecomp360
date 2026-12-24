# PS5 backend: interface design

Milestone 4.3. Date: 24 December 2026. For ReXGlue 0.15.0, `0a5135fa`. **No PS5 code exists yet. Every area below is "missing".** Nothing was tried on a console.

## 1. The shape

The backend is one library in its own GPL-3.0 repository, `recompstudio-ps5-runtime`. A game build links it with the ReXGlue libraries and the recompiled game into one program. It has two kinds of parts:

1. **Drivers** for screen, sound and controller. They implement ReXGlue's own interfaces and need no change in ReXGlue. The Linux prototype has working examples in `tools/static-prototype/src/stub_drivers.cpp`.
2. **Platform files** for memory, threads, clock and similar. ReXGlue already keeps these apart: each has a shared header and one file per system, such as `fiber_posix.cpp` and `fiber_win32.cpp`. The backend adds a `_ps5.cpp` file behind the same header.

A few places in ReXGlue itself must change. They stay as small local patches, because ReXGlue does not accept AI-written contributions.

## 2. Every area

"Fits" means the interface was read and has a place for what the PS5 needs. It does not mean the code exists.

| Area | Interface in ReXGlue | What the PS5 side does | Change to ReXGlue |
|---|---|---|---|
| Program entry | `REX_TITLE_APP`, `rex::app::TitleApp` | Normal `main`, then the hooks below | None |
| Runtime start | `App::OnRegisterCoreModules`, `OnModules`, `OnRegisterModules` | Hands over the linked modules | None. Proved in the prototype |
| Guest memory | `rex/memory/virtual_memory.h`, `src/kernel/memory.cpp` | Maps one block of direct memory at the addresses the guest expects, then checks the mirrored views | New platform file, a PS5 branch beside `MapViewsMac`, and allow `REX_PHYSICAL_OFFSET_IN_CODE` on x86-64 |
| Threads | `rex/platform/thread.h` | Large stacks in direct memory, user signals, no affinity | New platform file. Copy the Mac choices |
| Fibers | `rex::platform::Fiber` | Own x86-64 switch | New platform file. The header stores a `ucontext_t`, so it changes too |
| Faults | `rex/platform/exception_handler.h` | Reads registers from the console's signal data | New platform file, also for `crash_posix.cpp` |
| Clock | `rex::Clock` | CPU time counter | New platform file |
| Graphics | `IGraphicsDriver`, `IXenosGraphicsDriver` | Uses ReXGlue's own Vulkan driver with RADV linked in | Start from a linked function instead of a loaded library (`vulkan_instance.cpp`) |
| Display | `IUIDriver`, `NativeWindow` | One fixed screen | Add a screen type to `NativeWindow` and to `gpu::Surface`, and create it with `VK_KHR_display` |
| Sound | `rex::apu::IAudioDriver` | One thread that asks for 256 samples and passes them to `sceAudioOut`. ReXGlue mixes to stereo when the driver says 2 channels | None |
| Controller | `rex::hid::IInputDriver` | `scePad`. `PadType::kPS5` already exists | None for buttons, sticks, triggers and vibration. Light bar and trigger effects have no place and are left out |
| Files | `TitlePaths` settings, `IFileSystemProvider` | Reads the game from the app folder | Platform file for folders. Read disc images with `pread` instead of mapping them (`filesystem/container.cpp`) |
| Assets | `TitleApp::CreateGameSource` | Folder, package or disc image, as on the Mac | None beyond Files |
| Extra game modules (DLL files) | `src/kernel/module_registry.cpp` | Links them in | Accept a table of linked modules. Today they are always loaded as libraries |
| Start, exit, restart | `App::OnInit`, `OnStop`, `platform::Relaunch` | Hides the splash screen and restarts through the system service | Platform file for restart |
| Saves | `user_data_root` setting, ReXGlue's content manager | A folder the app may write to | None expected |
| Message boxes | `IUIDriver::ShowMessageBox` | Drawn by the app and used with the controller | Not studied fully |
| Log and crash report | `platform::CrashReporterOptions` | Writes to the app's data folder | Platform file |

## 3. What is missing

| Kind | Items |
|---|---|
| Drivers to write | Screen, sound, controller |
| Platform files to write | Memory, threads, fibers, faults and crash report, clock, folders, restart, text encoding (`iconv` is absent) |
| Small ReXGlue changes | PS5 platform name, linked Vulkan start, screen type, linked game modules, disc images without mapping, 16 KB page option on x86-64, one missing case in a RenderDoc header |
| Build | Cross-compile file, C++ library rebuilt with LLVM 20 (section 4), RADV built for the console |
| Unknown until hardware | Speed of the general renderer, memory limits, everything about timing |

## 4. The compile check

Clang 20 checked 334 of ReXGlue's runtime source files for its PS5 target, using the payload SDK's FreeBSD headers. It only read them. It wrote no object file or program.

| C++ library headers | Files accepted |
|---|---|
| LLVM 20, source as it is | 300 |
| LLVM 20, after two one-line changes to window and RenderDoc headers | **327** |
| LLVM 18, after the same two changes | **4** |

- With LLVM 20, one of the seven refused files only lacked a header that the build generates. The other six are the threads, faults, crash report, environment and text files, and the Vulkan presenter's X11 part. These are the same areas the reference changes.
- With LLVM 18 nearly everything stops at `std::atomic_ref`, which arrived in LLVM 19. **The payload SDK's script builds LLVM 18.1.8, so its C++ library has to be rebuilt with a newer version.** LLVM 18.1.3 headers from Ubuntu stood in for it here.
- An accepted file can still fail to link or behave wrongly. The check pretends to be Linux, so calls such as `mmap` with Linux-only behaviour pass it.

## 5. Rules for the backend

- Each area carries one status: `missing`, `written`, `compiles` or `tested on hardware`. Only a recorded test on a console gives the last one.
- Code copied from the reference stays in the GPL-3.0 repository, with its notice. Crackdown patches are never used.
- Only published homebrew headers and toolchains. No Sony SDK files, no system files taken from a console.
- The backend stops at a linked, unsigned program. Signing is a project decision for Phase 5.
