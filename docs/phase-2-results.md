# Phase 2 results

Date: 2026-12-23. Mac: Apple silicon, macOS 27.3, Xcode 27.3. ReXGlue 0.15.0, commit `0a5135fadf3befbf7782a7417cef68c730c5b443`.

**The app now takes a game from its original file to a compiled Mac program. No game has been started yet, so nothing here says that a game works.**

## Commands

| Command | Result | Output |
|---|---|---|
| `swift test` | 76 tests passed. One of them, the source build of ReXGlue, only runs when asked | `logs/swift-test.log` |
| The same with `RECOMPSTUDIO_SOURCE_BUILD=1` and `--filter buildsFromSource` | Passed in 256 s | |
| `tools/build.sh Release` and `Debug` | Succeeded | `logs/xcodebuild-Release.log`, `logs/xcodebuild-Debug.log` |
| `tools/uitest.sh` with `TEST_RUNNER_REAL_IMAGE` set to the N3 disc image | 8 of 8 passed | `logs/uitest.log`, pictures in `logs/screenshots` |

## Milestones

| # | Result |
|---|---|
| 2.1 Process runner | Passed. Output arrives while the tool runs. Cancelling also stops a tool that ignores the first two signals, and its child. A missing tool is named with its path |
| 2.2 Tools | Passed. CMake, Ninja, Git, Apple Clang and the Vulkan SDK are found with their versions, or reported as missing, too old or broken with a way to install them |
| 2.3 SDK setup | Passed. The app downloaded the package, checked its SHA-256 and started it. The files had no quarantine mark. A package with a wrong checksum is deleted without being unpacked. The source build was run by the app's SDK service in a test, not by clicking its button |
| 2.4 Project files | Passed for a folder, a package and a disc image. ReXGlue's `init` accepts only a folder, so the app sets the two game paths in the new manifest afterwards |
| 2.5 Code generation | Passed. The bad file shows `0x82001600, called from 0x82001000` |
| 2.6 Build | Passed. The result comes from the exit code. The app also checks that CMake used the chosen SDK |
| 2.7 Real game | Passed with N3, see below |
| 2.8 Other sources | Passed for a real disc image, and for a made up disc image and package. **No real package has been tried** |

## N3, from its disc image, through the app

| Item | Result |
|---|---|
| Code generation | Exit code 0, no unresolved functions, no hints needed, 93.7 MB of code |
| Release build | Exit code 0, a Mac program was linked. An earlier build in Terminal took 38 s |
| Cancelled build | Recorded as cancelled. The next build finished |
| Quitting during a build | The app asks, stops the build, and shows it as cancelled after a restart. No process was left |
| Original file | Same SHA-256 (checksum not shown), size and date as before the first run |

All test projects of N3 were in temporary folders and are not in the app's project list.

## Found and fixed while testing

- After code was written despite errors, ReXGlue calls the project up to date and no longer reports the errors. RecompStudio remembers such a run, marks the builds made from it, and makes the next normal run check everything again.
- That mark was not saved at first. A test found it.
- CMake prints on two streams that can mix, which gave an empty warning.
- The first Generate button opened a menu instead of starting. It is now a plain button with a separate menu.

## Differences from the plan

- A build is stored as a `run` with a configuration. There is no separate `build` table.
- No TOML library was added. The app only changes two lines, and refuses a manifest in another form.
- An imported project stays read only until you allow ReXGlue to write into it. RecompStudio never edits its manifest.
- The log of every run is in the project folder, in `logs`.

## Limits

- The app reads problems only from the output of ReXGlue 0.15. Other versions run, but without a list of problems.
- Game modules in DLL files are not added yet. That is milestone 3.7.
- For packages and disc images, a change is noticed by size and date, not by checksum.
- During the first seconds of a build, ReXGlue checks the code again and Ninja shows nothing until that ends.
- Not clicked in a test, only read in code: Clear and Choose for the extra tools folder, Use Another, Remove from List for an SDK, Create Again, Write Code Despite Errors, Allow Writing, Generate Even If Up to Date and Show in Finder. The services behind the ones that run tools are tested.
