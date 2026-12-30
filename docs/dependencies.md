# Dependencies

Checked on 2026-12-23.

## The app

Its own code is under GPL-3.0-or-later (`LICENSE`), like the PS5 part. It uses one outside package, [Sparkle](https://github.com/sparkle-project/Sparkle) 2.11.1 for updates (MIT, `SDKData/licences/Sparkle.txt`), pinned to that exact version in the Xcode project. Everything else comes with macOS or Xcode: SwiftUI, AppKit, Observation, CryptoKit (SHA-256) and the system SQLite library. The tests use Swift Testing and XCTest.

## Data and code from others in the app

| What | From | Licence |
|---|---|---|
| `SDKData/exports`, one file for each ReXGlue version, the names, ordinals and state of the console functions | The source of ReXGlue, read by `tools/make_sdk_exports.py` | BSD-3-Clause, `SDKData/licences/ReXGlue-SDK.txt` |
| `SDKData/profiles/4D5307DB-0.0.0.3.json`, four addresses and two known problems | https://github.com/Tzeentchnet/N3-Ninety-Nine-Nights-Recomp, commit `c285986` | BSD-3-Clause, `SDKData/licences/N3-Ninety-Nine-Nights-Recomp.txt` |

`SDKData/xexinfo` is this project's own code. `tools/add_app_parts.sh` compiles it into the app for the ReXGlue package that the app carries. For any other SDK the app builds it with CMake and Ninja on the Mac of the person using it.

## Tools the app runs

They run as separate programs. The app contains ReXGlue and its own helper, `xexinfo`, which is linked to the ReXGlue libraries. It contains none of the others.

ReXGlue publishes a Mac package for 0.16.1, but without this project's repairs for games. So `tools/make_mac_sdk.sh` builds one from the unchanged tag with `SDKData/sdk-patches/0.16.1-mac.patch`, and the app carries it. The patch repairs three faults in games on the Mac: thin lines along the edges of triangles (Forza Motorsport 3), a cache drive that a game creates itself (Forza Motorsport 3) and flashing shapes (Halo 3). PS5 builds get the last two as own patches, and the first one cannot occur there, because it needs MoltenVK. Since version 0.5.4 its translator also keeps the pauses of waiting loops, for PS5 games too. It also knows three more instructions that set how numbers are rounded (`mtfsfi`, `mtfsb0` and `mtfsb1`). Portal 2 stopped at the first one right at the start. It reads jump tables with up to 4,096 places instead of 512 (Mass Effect stopped at its start), and a jump into the inside of another function gets an entry there instead of a stop (Bayonetta). A jump table whose address ends in four zeros was read one place too early, because the translator added a number from an earlier instruction to it. In Need for Speed: Most Wanted (2012) an online part of the game was then stored in the wrong place, and the game stopped right after Start. That game also takes work off a list without a lock. The Xbox 360 notices when another thread took and gave back the same item meanwhile, but the translated code compared only the number and gave one piece of work out twice, so the picture stayed black or the game stopped after its first scene. The translator now recognises such lists and counts what is taken from them. ReXGlue 0.16.1 itself repaired `mtfsf` with a part of the fields, which changed the wrong ones, and translates `crnot`, `crclr`, `crset`, `crmove` and `rotld`. Two vector instructions give the Xbox 360's result outside the range of their numbers. A dot product (`vmsum3fp128`, `vmsum4fp128`) that becomes too large is "not a number" there and was infinite here, so the search for a contact in Forza Horizon stopped before its first step and read a wrong address. A power of two (`vexptefp`) with an exponent below -127 or above 128 was a random number instead of zero or infinite. DLL files with the same name in different folders get names of their own, and a program can start itself again (The Orange Box). The threads that mix the sound no longer miss each other. ReXGlue translates a game again only when its own version or the game's files change, so the patch adds a number of its own to that check (`output_stamp.cpp`). Raise it with every change to the translated code, or updated apps keep the old code. The libraries are BSD-3-Clause and the tool `rexglue` is GPL-2.0-or-later. Its source is the tag and that patch. The package holds the licences, the patch and a note that ReXGlue's authors did not make it.

| Dependency | Version | Where | Source |
|---|---|---|---|
| ReXGlue source | 0.16.1, commit `62ca06cdb403dcd7c3b87407d8295d6ec90d5e60` | `ThirdParty/rexglue-sdk-0.16.1` | https://github.com/rexglue/rexglue-sdk |
| ReXGlue SDK for the Mac | 0.16.1 | `ThirdParty/rexglue-prebuilt-0.16.1` for the build and the tests. The app unpacks its own copy to `~/Library/Application Support/RecompStudio/SDKs` | Built by `tools/make_mac_sdk.sh`. The SHA-256 is in `SDKCatalog.swift` |
| Apple Clang | 21.0.0 | Xcode | Apple |
| Git, for a source build only | | Xcode | Apple |
| Vulkan SDK with MoltenVK | 1.4.363.1 | `~/VulkanSDK/1.4.363.1` | https://vulkan.lunarg.com |
| CMake | 4.5.2 | Homebrew | https://cmake.org |
| Ninja | 1.13.2 | Homebrew | https://ninja-build.org |

- ReXGlue brings its own libraries as Git submodules. They are listed in its `.gitmodules`, each with its own licence.
- Building ReXGlue also created an entry in `~/.cmake/packages/rexglue`, so that CMake finds it.
- ReXGlue's maintainers do not accept code, issues or pull requests written by AI. Keep changes to it out of this project.
- The app pins one ReXGlue release in `XRecomp360/Services/ReXGlue/SDKCatalog.swift`. Each project records the version and commit it uses.
- Read ReXGlue's `LICENSE` before sharing anything built with it.

## Tools for the PS5 build

In `ThirdParty/ps5-check`. The app runs them through the scripts of `xrecomp360-ps5-runtime` when a person builds for the PS5. It contains none of them. The setup on the Make .pkg page downloads them from the addresses in `Services/PS5/PS5SetupCatalog.swift` and compares each with a checksum or commit.

| Dependency | Version | Source | Licence |
|---|---|---|---|
| Lima | 2.3.1 | https://github.com/lima-vm/lima | Apache-2.0 |
| Ubuntu | 24.04 cloud image and 24.04.5 base archive | https://ubuntu.com | Mixed |
| Clang, lld and the LLVM tools | 20.1.2, the packages `clang-20`, `lld-20` and `llvm-20` of Ubuntu, once for Intel and once for ARM | https://ubuntu.com | Apache-2.0 with LLVM exception |
| LLVM source | 20.1.8 | https://github.com/llvm/llvm-project | Apache-2.0 with LLVM exception |
| PS5 payload SDK | commit `dfcd88c5b30c6afd60a8ee771e46fef23e6a6aa0` | https://github.com/ps5-payload-dev/sdk | GPL-3.0-or-later, FreeBSD headers BSD |

## Package tools

In `ThirdParty/pkg-tools`, next to the PS5 build tools. `xrecomp360-ps5-runtime/make-pkg.sh` runs them, and the app runs that script. The app contains none of them. The setup downloads UltraPack and Packwright from the release pages of their authors, and the source of the converter from its repository.

| Dependency | Version | Source | Licence |
|---|---|---|---|
| PS5 UltraPack | 3.0.0 | https://github.com/knutwurst/ps5-ultrapack | GPL-3.0-or-later |
| ps5-native-app-boilerplate | commit `30597512539e7edfde079cbcaf4a626bc0a948c5` | https://github.com/mpereiraesaa/ps5-native-app-boilerplate | GPL-3.0-or-later. Only the converter in `tooling/native`, built in the Linux system for small game updates |
| Packwright | 1.5.3 | https://github.com/itsmemac/Packwright | GPL-3.0 |

- UltraPack holds key material for the package formats of the PS4 and PS5 (`Util/Keys.cs`, `Keys/ProsperoKeys.cs` and `.pem` and `.bin` files in its source). It comes from the older open tools LibOrbisPkg and LibProsperoPkg. Some of these are Sony's keys, not the authors' own. So the app never contains the tool or hands it on, and each person gets it from its author. Packwright holds no keys.

## PS5 graphics driver

In the Linux build machine, and for development in `ThirdParty/ps5-graphics`, and only for `xrecomp360-ps5-runtime/graphics`.

| Dependency | Version | Source | Licence |
|---|---|---|---|
| PS5_Mesa | commit `25771336e69cad54f8d8a6dacdfa198fd00cf9a9` (Mesa 26.2.0) | https://github.com/mihawk-99/PS5_Mesa | Mesa's licences, mostly MIT. Its own files are MIT |
| PS5_Vulkan | commit `7f492b4c6f67a4e8c8c67a4272cfeef22abea9cc` | https://github.com/mihawk-99/PS5_Vulkan | GPL-3.0-or-later. Read for build steps and facts. Its converter, start file and `libc.prx` source are used to build the installed app |
| Meson | 1.6.1 | https://github.com/mesonbuild/meson | Apache-2.0 |
| Ubuntu packages | glslang-tools, python3-mako, python3-yaml, python3-packaging, libclang-20-dev, libclang-cpp20-dev, libclc-20-dev, libllvmspirvlib-20-dev, spirv-tools, bison, flex, pkg-config, zlib1g-dev, meson. For the Linux test also libdrm-dev, libelf-dev, libudev-dev | https://ubuntu.com | Mixed |

- A program that contains the driver must be shared together with Mesa's licence texts.

## Tools for this repository

`tools/make_synthetic_xex.py`, `tools/make_sdk_exports.py` and `tools/uitest.sh` use the Python that comes with Xcode.
