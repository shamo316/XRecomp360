# What works on this Mac: ReXGlue

Date: 2026-12-23. Status: **the source build and the prebuilt package both work on this Mac.** No real game has been tried.

## Machine

| Item | Found |
|---|---|
| Mac | Apple silicon, arm64, 10 cores, 16 GB RAM |
| macOS | 27.3 (26C62) |
| Xcode | 27.3 (27C47), macOS SDK 27.3 |
| Swift | 6.4.4 |
| Compiler | Apple clang 21.0.0 |
| Git / Python | 2.54.0 / 3.9.6 |
| Homebrew | installed |
| CMake | 4.5.2, installed with Homebrew for this project |
| Ninja | 1.13.2, installed with Homebrew for this project |
| Vulkan SDK | LunarG 1.4.363.1 in `~/VulkanSDK`, installed for this project. The download matched LunarG's published SHA-256 |

## ReXGlue source

- Folder: `ThirdParty/rexglue-sdk` (1.5 GB with submodules)
- Branch `main`, tag `v0.15.0`, commit `0a5135fadf3befbf7782a7417cef68c730c5b443` (2026-12-13)

```
git clone https://github.com/rexglue/rexglue-sdk.git ThirdParty/rexglue-sdk
git submodule update --init --recursive
```

Both succeeded. The submodules took 69 seconds.

## What the source requires on macOS

- macOS 13.3+, Xcode 26+ (AppleClang 17+), CMake 3.25+, Ninja. (`docs/site/pages/getting-started.md`, `CMakeLists.txt`)
- LunarG Vulkan SDK 1.4.328 or newer, for the loader and MoltenVK. Configure requires it: `thirdparty/CMakeLists.txt` calls `find_package(Vulkan 1.4.328 REQUIRED COMPONENTS MoltenVK)`.
- The project's own macOS CI uses Vulkan SDK 1.4.363.1 and the `mac-arm64` preset.

This Mac's macOS, Xcode and compiler meet those minimums. The compiler is newer than the stated minimum, and the SDK builds its own code with `-Werror`, so new warnings could stop the build.

## Documented build

```
cmake --preset mac-arm64
cmake --build out/build/mac-arm64 --target install
export PATH="$PWD/out/install/mac-arm64/bin:$PATH"
rexglue --help
```

Result on this Mac, with `source ~/VulkanSDK/1.4.363.1/setup-env.sh` first:

| Step | Result | Time |
|---|---|---|
| Configure | exit 0 | 24 s |
| Build and install (Debug, Release, RelWithDebInfo) | exit 0, 9 linker warnings | 3 min 1 s |

Disk use is 3.7 GB for `out`. The SDK's own tests were not run. Full output: `docs/logs/rexglue-configure.log` and `docs/logs/rexglue-build.log`.

The install step also writes outside this folder: it creates `~/.cmake/packages/rexglue/<hash>`, so CMake can find the SDK. A project configured on this Mac without `CMAKE_PREFIX_PATH` can therefore pick up this build.

## macOS facts from the source (read, not tested here)

- Presets: `mac-arm64` and `mac-amd64`. The release workflow has a `mac-arm64` runner and none for `mac-amd64`.
- v0.15.0 and v0.14.0 have a prebuilt `mac-arm64` package. No Intel Mac package. The four most recent nightlies checked have no Mac package.
- Graphics on macOS: Vulkan through MoltenVK. Direct3D 12 is Windows only. A `null` driver exists that draws nothing.
- On macOS the Vulkan settings `require_geometry_shader` and `require_fill_mode_non_solid` default to false.
- arm64 Macs have 16 KiB pages, so recompiled code adds the `0x1000` offset to addresses at or above `0xE0000000` in code (`cmake/rexglue_physical_offset.cmake`).
- `rexglue` logs to standard error. Exit codes: 0 success, 1 failed command, 64 command line error.
- License: the SDK is BSD style, with portions from Xenia. The `rexglue` tool is GPL 2.0 or later.
- Upstream does not accept AI generated code, issues or pull requests (`docs/site/pages/contributing.md`).

## Prebuilt package

`ThirdParty/rexglue-prebuilt-0.15.0`, SHA-256 `19bb730bb1c5a29f0b58be37d08a9d53b071932e781481bef80ce54f11a05365`, which matches GitHub's digest.

- `rexglue --version` prints 0.15.0, exit 0.
- The signature is ad hoc, without a Developer ID. `spctl` reports "rejected". It runs because `curl` adds no quarantine mark. A browser download was not tested.
- `rexglue init` works. Plain `cmake --preset mac-arm64` could not find the SDK. With `-DCMAKE_PREFIX_PATH=<package folder>` it configures.

## Synthetic executable, with the prebuilt package

`tools/make_synthetic_xex.py <output> good|bad` makes a tiny XEX with no game data.

| Test | Result |
|---|---|
| Codegen, `good` | exit 0, 11 files written |
| Codegen, `bad` | exit 1, unresolved call to `0x82001600` from `0x82001000` |
| Build, `good`, Release | exit 0 in 1.5 s, an arm64 executable |

The XEX was unchanged by every run. Output: `docs/logs/synthetic-*.log`.

## Checks before Phase 2 (architecture section 12, items 4 to 6)

Done on 2026-12-23 with the prebuilt package. All three passed.

| Check | Result |
|---|---|
| 4. Quarantine mark | A Swift program downloaded the package with `URLSession`. The file had the published SHA-256 and no `com.apple.quarantine` mark. The same download from inside the app is recorded in `phase-2-results.md` |
| 5. Cancelling a build | `cmake --build` was interrupted (SIGINT) while 12 compilers ran. `cmake`, `ninja` and every `clang` were gone 0.6 seconds later. Foundation's `Process` starts the tool in its own process group. Ninja puts each compiler in a further group and stops them itself, so a forced kill has to look for them separately |
| 6. Synthetic program, null driver | It opened a full screen window and stayed open. On SIGTERM it closed in 0.2 s with exit code 0. The Debug build with the Vulkan driver (MoltenVK) created its swapchain and also closed with exit code 0. The synthetic program draws nothing, so this says nothing about pictures |

`--perf.exit_after_seconds` did not end the synthetic program. It counts from the first frame, and there is none.

## Still to test

1. Whether a real game starts. Phase 2 does not cover this
2. A package (STFS or SVOD) of a real game
3. Any other game
