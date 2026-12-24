# XRecomp360

A native Mac app for working on Xbox 360 recompilation projects. It is meant for any Xbox 360 game you are allowed to use. The aim is one place for the whole path: game files, analysis, recompilation with [ReXGlue](https://github.com/rexglue/rexglue-sdk), fixes, a native build, and an experimental PS5 build.

**The app organises projects, shows what is inside an Xbox 360 executable, generates C++ code from it, tracks what is missing, and builds a Mac program. As an experiment it also makes a `.pkg` for a jailbroken PS5 from your own game copy. It does not start games, and a program that compiles is not a game that works.**

## Open the app

Open `RecompStudio.xcodeproj` in Xcode and press Run, or build it in Terminal:

```bash
tools/build.sh Release
```

```bash
open "DerivedData/Build/Products/Release/XRecomp360.app"
```

You need an Apple silicon Mac with macOS 14 or newer, and Xcode with Swift 6. It was built and tested only on macOS 27.3 with Xcode 27.3. The app is signed for this Mac only. It is not ready to give to others.

## From a game to a Mac program

1. Create a project and choose the game: a folder, a package or a disc image.
2. Open **Recompiler** and choose **Set Up** to download ReXGlue (36 MB), or use a copy you already have.
3. Choose **Create**, then **Generate**, then **Build**. The output, problems and history are at the bottom of the page.

4. Open **Game Analyzer** and **Compatibility** to see the functions and what is missing.

You also need CMake and Ninja. The page says so if they are missing:

```bash
brew install cmake ninja
```

## From a game to a PS5 package

This is an experiment. One game, N3, was played on one PS5 (system 13.60) this way. Another game may not start, or may need fixes of its own.

1. Do steps 1 to 3 above up to **Generate**.
2. Open **PS5 Builder**. Under Build Tools choose the folder made with `tools/ps5-check/README.md`, and under PS5 Backend the folder `recompstudio-ps5-runtime`.
3. Set the name, the app id and an icon. Each game on a console needs its own app id.
4. Choose **Unpack**, then **Build**, then **Make .pkg**. The Linux build system starts for the build and stops after it.

The package and the unpacked files are in `ps5` in the ReXGlue project folder. They hold your game: keep them to yourself. The package is fake-signed, so it installs only on your own console that was opened for homebrew. Plan free space for about five times the size of the game.

It works with games that start from one `default.xex`. Projects with several releases or DLL modules are refused for now.

## What works

- **Projects:** create, edit, search, make active, remove from the list, and open again from its folder. Each project keeps its own data.
- **Game files:** a folder with an executable, a package (STFS or SVOD) or a disc image (GDFX). The app recognises them by their first bytes.
- **Import:** reads an existing ReXGlue project and does not change it.
- **Checks:** the size, date and SHA-256 of the executable, and a warning when it changes or goes missing. Packages and disc images are compared by size and date only.
- **Recompiler:** sets up ReXGlue, creates its project, generates code and builds it. It shows the real output, stops on Cancel, and keeps a log and history of every run.
- **Game Analyzer:** title ID, sections, imports and exports, and a searchable table of all functions with their real status. You can add notes, record tests, and create hooks that ReXGlue never overwrites.
- **Compatibility:** twelve categories, from the Xbox kernel to system timing, with the console functions a game uses and what the SDK has for each. Nothing is shown as tested without a recorded test.
- **Hints, profiles, releases and modules:** tell ReXGlue where a function starts, share what you know about one exact release, and keep several releases or DLL modules in one project.
- **Reports:** analysis and missing functions, as Markdown or CSV. They hold names, addresses and counts, and no game code.
- **PS5 Builder:** unpacks the game, builds the PS5 program, and packs and checks the `.pkg`. It also shows which build tools are present, and which of 18 areas of the PS5 runtime were tested on a console.
- **Logs and Settings:** search, filter and copy the log. Choose the theme, the default project folder and what is recorded.

## What is not built yet

| Section | Phase |
|---|---|
| Runtime: starting a built game from the app | Later |
| PS5 programs from several releases or DLL modules | Later |
| Setting up the PS5 build tools from the app | Later |

Runtime is in the sidebar, marked "Later", and has no controls. Details are in [docs/roadmap.md](docs/roadmap.md).

## Your files

The app only reads the original game files. It refuses to put project data or output inside the game folder. XRecomp360 itself does not decrypt anything or get around copy protection. Reading the executable is done by ReXGlue.

| What | Where |
|---|---|
| Projects, unless you choose another folder | `~/RecompStudio Projects` |
| Project list, and ReXGlue in `SDKs` | `~/Library/Application Support/RecompStudio` |
| Small helper that reads executables | `Helpers` in the same folder |
| Generated code, hooks and builds | `rexglue` in the project folder |
| Unpacked game, PS5 program and packages | `rexglue/ps5` in the project folder |
| Files from before a change for several releases | `backups` in the project folder |
| Log of each tool run | `logs` in the project folder |
| Logs | `~/Library/Logs/RecompStudio` |

## Tests

```bash
swift test
```

```bash
tools/uitest.sh
```

The second one opens the app and controls the mouse and keyboard for about six minutes, and downloads ReXGlue once. Its files are made up and are deleted afterwards. Some core tests need ReXGlue in `ThirdParty` and are skipped without it. Results: [Phase 1](docs/phase-1-results.md), [Phase 2](docs/phase-2-results.md), [Phase 3](docs/phase-3-results.md), [Phase 4](docs/phase-4-results.md).

To take a game of your own from its image to a built program in a new folder, without starting it:

```bash
REAL_IMAGE="/path/to/game.iso" REAL_FOLDER=/tmp/new-folder swift test --filter RealImageTests
```

To go from a game of your own to a PS5 package in a new folder, with the real PS5 tools:

```bash
PS5_LIVE_GAME="/path/to/game.iso" PS5_LIVE_OUT=/tmp/new-folder swift test --filter PS5BuilderTests
```

## Folders

| Folder | Contents |
|---|---|
| `RecompStudio/Models`, `Services` | The core, with no interface code. Built and tested as a Swift package |
| `RecompStudio/App`, `ViewModels`, `Views` | The app |
| `RecompStudio/SDKData` | Export lists of ReXGlue, the list of PS5 areas, game profiles, licences and the source of the helper |
| `Tests` | Core and interface tests |
| `tools/static-prototype` | Linux test that links ReXGlue into one program. Not for a console |
| `tools/ps5-check` | Sets up the Linux system with the PS5 compiler and library |
| `recompstudio-ps5-runtime` | Separate GPL-3.0 folder for PS5 code. Holds two console test programs |
| `docs` | [Design](docs/architecture.md), [roadmap](docs/roadmap.md), [dependencies](docs/dependencies.md) and [ReXGlue on this Mac](docs/macos-toolchain-findings.md) |
| `ThirdParty` | ReXGlue. Not part of this project's own code |
