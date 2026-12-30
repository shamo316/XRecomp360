# Setup of the PS5 tools

The first time, the page **Make .pkg**, on which the app opens, shows **Set Up**. It downloads and builds everything a `.pkg` needs, in `~/Library/XRecomp360`. It asks for no password, and needs no Xcode, Homebrew or Terminal. If Rosetta is missing, macOS asks to install it. It took 25 minutes on an Apple silicon Mac on 24 December 2026, and the finished folder has 6.6 GB. The page asks for 15 GB of free space.

## What the app contains

- Our own PS5 runtime as source, GPL-3.0, in `Contents/Resources/PS5Runtime` with its licence.
- The helper `xexinfo`, linked to the BSD libraries of ReXGlue, in `Contents/Helpers`.
- The Mac package of ReXGlue 0.16.1 in `Contents/Resources`, with this project's repairs, which ReXGlue's own package does not have. See [dependencies.md](dependencies.md).
- The setup scripts, in `SDKData/ps5-setup`.

It contains none of the other tools. `Services/PS5/PS5SetupCatalog.swift` lists each one with its address, licence, and checksum or commit, and the page shows the list before anything is downloaded. Ubuntu packages are the exception to the fixed versions: `apt` gets the current ones and checks their signatures.

UltraPack holds keys from Sony's package formats, see [dependencies.md](dependencies.md). Do not add it to the app, a release or a repository.

## Steps

| Step | What it does |
|---|---|
| `check` | macOS, processor, free space, Rosetta |
| `macTools` | Lima, UltraPack and Packwright |
| `linux` | Ubuntu in a virtual machine, and an x86-64 Ubuntu in it that runs through Rosetta |
| `packages` | Clang 20 and the build packages |
| `sources` | The source of the PS5 toolkit, graphics driver and converter, by commit |
| `toolkit`, `cxx` | Builds the PS5 toolkit and the C++ library |
| `graphics` | Builds the graphics driver |
| `rexglue` | The source of ReXGlue, by commit. It comes after the tools, so that a new version of ReXGlue does not build them again |
| `compiler` | The same Clang 20 for ARM, in the Linux system itself. Games are compiled with it, because it needs no translation by Rosetta. It is near the end, so that an older setup only adds this step |
| `converter` | The tool that turns a program into a small game update: eight source files of one commit, checked against a checksum and compiled. A problem here does not stop the setup |
| `finish` | Deletes the downloads and stops Linux |

`setup.json` in the folder says which steps are done. After a cancel or an error, **Continue** starts at the step that was not finished. When a newer app changes a step, that step and all later ones run again. The page then shows **Continue Setup**, and games wait until it is done. The step `converter` is the exception. Without it, only small game updates cannot be made, and the page **Game Updates** offers to add it.

The path is short and has no space because the socket of Lima allows 103 bytes.

## Which tools a build uses

1. Folders chosen under Build Tools and PS5 Backend.
2. The setup in `~/Library/XRecomp360`.
3. `ThirdParty` and `xrecomp360-ps5-runtime`, when the app is still in the repository.

## Test it as on a Mac without developer tools

Both tests hide Xcode's tools and skip the folders of Homebrew. The first needs 15 GB, an internet connection and about 25 minutes on an Apple silicon Mac. Use a short path without spaces.

```bash
PS5_SETUP_ROOT=/short/folder PS5_BACKEND=$PWD/xrecomp360-ps5-runtime swift test --filter realSetup
```

```bash
PS5_SETUP_ROOT=/short/folder FRESH_APP=/path/XRecomp360.app FRESH_GAME=/path/game.iso FRESH_OUT=/new/folder swift test --filter gameToPackageOnAFreshMac
```

`PS5_SETUP_STOP=sources` cancels in that step, to test that it continues.

Result on 24 December 2026, Apple silicon, macOS 27.3: the setup finished, also after a cancel in `sources`. Its C++ library, C library, start code and graphics driver are the same files as those of the older setup by hand. With it, the made-up test program and N3 became checked packages. The generated N3 code and the size of its program are the same as before. These packages were not run on a console.

Result of the step `compiler` on 26 December 2026, M2 Pro, in the tools that V0.5.2 had set up: 30 seconds for this step alone, and no other step ran. The compiler has the same version as the Intel one, 20.1.2. Halo 3's program, built by both with the same build time, is the same file. `build.sh` also skips the start scripts of the toolkit for files that are only compiled, because those start a dozen Intel programs for each file.

| Halo 3's PS5 program | Intel compiler | ARM compiler |
|---|---|---|
| The first game after the setup or an update of ReXGlue | 9:33 | 2:39 |
| A game after another one | 3:04 | 1:19 |

Without the ARM compiler, `build.sh` uses the Intel one. `INTEL_COMPILER=1` does the same for a comparison, and `SOURCE_DATE_EPOCH` sets the build time.

Not tested: another Mac, a Mac without Rosetta, and macOS older than 27.3. For another person the app also needs a Developer ID signature and Apple's notarization, or macOS blocks it at the first start.
