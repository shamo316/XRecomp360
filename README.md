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

XRecomp360 is for Macs with Apple silicon only. You need macOS 14 or newer, and Xcode with Swift 6. It was built and tested only on macOS 27.3 with Xcode 27.3. The app has no Apple signature, so macOS blocks its first start on another Mac until it is allowed under **System Settings > Privacy & Security**. It was not tried on a second Mac yet.

To make a disk image of the app for another Mac, from the committed code (the version is `MARKETING_VERSION`, and each release also raises `CURRENT_PROJECT_VERSION`, in the Xcode project, now 0.2.0):

```bash
tools/release.sh
```

It builds in a neutral folder, stops when the app holds a name or path of this Mac, and writes `releases/XRecomp360-V0.2.0.dmg`. It publishes nothing.

## From a game to a Mac program

1. Create a project and choose the game: a folder, a package or a disc image.
2. Open **Recompiler** and choose **Set Up** to download ReXGlue (36 MB), or use a copy you already have.
3. Choose **Create**, then **Generate**, then **Build**. The output, problems and history are at the bottom of the page.

4. Open **Game Analyzer** and **Compatibility** to see the functions and what is missing.

Building a Mac program also needs CMake, Ninja and Apple's compiler. The Recompiler page downloads the first two when they are missing. The compiler comes with Xcode 26 or newer. A PS5 package needs none of these.

## From a game to a PS5 package

This is an experiment. Two games were played on one PS5 (system 13.60) this way. Another game may not start, or may need fixes of its own.

1. The app opens on **Make .pkg**. The first time, choose **Set Up**. The app downloads and builds all PS5 tools by itself. You need no Xcode, Homebrew or Terminal.
2. Choose **Choose Game and Make .pkg…**. The app does the rest and shows each step.
3. When a step cannot be done, it stops and says why. The next run goes on with what is there.

What it does by itself, what it cannot do, and how to repair a game that stopped on the console: [docs/automatic-package.md](docs/automatic-package.md).

What the setup downloads, from where and under which licence is on the page before it starts, and in [docs/ps5-setup.md](docs/ps5-setup.md). An app that is still in the folder it was built in uses the tools in `ThirdParty` instead, when they are there. Other folders can be chosen on the **PS5 Builder** page, under Build Tools and PS5 Backend. The picture in the PS5 library shows the game and its name. The name, app id and icon can be changed on the **PS5 Builder** page, where each step can also be done alone. Each game on a console needs its own app id. The Linux build system starts for the build and stops after it.

The package and the unpacked files are in `ps5` in the ReXGlue project folder. They hold your game: keep them to yourself. The package is fake-signed, so it installs only on your own console that was opened for homebrew. Plan free space for about five times the size of the game.

It works with games that start from one `default.xex`. Projects with several releases or DLL modules are refused for now.

## What works

- **Projects:** a new project starts with the game, which gives it a name that can be changed. Create, edit, search, make active, remove from the list, and open again from its folder. Each project keeps its own data.
- **Game files:** a folder with an executable, a package (STFS or SVOD) or a disc image (GDFX). The app recognises them by their first bytes.
- **Import:** reads an existing ReXGlue project and does not change it.
- **Checks:** the size, date and SHA-256 of the executable, and a warning when it changes or goes missing. Packages and disc images are compared by size and date only.
- **Recompiler:** sets up ReXGlue, creates its project, generates code and builds it. It shows the real output, stops on Cancel, and keeps a log and history of every run.
- **Game Analyzer:** title ID, sections, imports and exports, and a searchable table of all functions with their real status. You can add notes, record tests, and create hooks that ReXGlue never overwrites.
- **Compatibility:** twelve categories, from the Xbox kernel to system timing, with the console functions a game uses and what the SDK has for each. Nothing is shown as tested without a recorded test.
- **Hints, profiles, releases and modules:** tell ReXGlue where a function starts, share what you know about one exact release, and keep several releases or DLL modules in one project.
- **Reports:** analysis and missing functions, as Markdown or CSV. They hold names, addresses and counts, and no game code.
- **Make .pkg:** the first page. It sets up the PS5 tools once, and then goes from a game to a checked `.pkg` with one button.
- **PS5 Builder:** the same work one step at a time: unpacks the game, builds the PS5 program, and packs and checks the `.pkg`. It also shows which build tools are present, and which of 18 areas of the PS5 runtime were tested on a console.
- **Logs and Settings:** search, filter and copy the log. Choose the theme, the default project folder and what is recorded.

## What is not built yet

| Section | Phase |
|---|---|
| Runtime: starting a built game from the app | Later |
| PS5 programs from several releases or DLL modules | Later |

Runtime is in the sidebar, marked "Later", and has no controls. Details are in [docs/roadmap.md](docs/roadmap.md).

## Your files

The app only reads the original game files. It refuses to put project data or output inside the game folder. XRecomp360 itself does not decrypt anything or get around copy protection. Reading the executable is done by ReXGlue.

| What | Where |
|---|---|
| Projects, unless you choose another folder | `~/RecompStudio Projects` |
| Project list, and ReXGlue in `SDKs` | `~/Library/Application Support/RecompStudio` |
| CMake and Ninja, if the app downloaded them | `Tools` in the same folder |
| PS5 build tools with their Linux system | `~/Library/XRecomp360`. **Remove…** on the PS5 Builder page deletes it |
| Helper that reads executables, for an SDK that the app did not download itself | `Helpers` in `~/Library/Application Support/RecompStudio` |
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

To set up the PS5 tools in a new folder and make a package with them as on a Mac without developer tools, see [docs/ps5-setup.md](docs/ps5-setup.md).

## Folders

| Folder | Contents |
|---|---|
| `RecompStudio/Models`, `Services` | The core, with no interface code. Built and tested as a Swift package |
| `RecompStudio/App`, `ViewModels`, `Views` | The app |
| `RecompStudio/SDKData` | Export lists of ReXGlue, the list of PS5 areas, game profiles, licences and the source of the helper |
| `Tests` | Core and interface tests |
| `tools/static-prototype` | Linux test that links ReXGlue into one program. Not for a console |
| `tools/ps5-check` | Checks of the PS5 compiler and library with a prototype. The setup itself is in `RecompStudio/SDKData/ps5-setup` |
| `recompstudio-ps5-runtime` | Separate GPL-3.0 folder for PS5 code. Holds two console test programs |
| `docs` | [Design](docs/architecture.md), [roadmap](docs/roadmap.md), [dependencies](docs/dependencies.md) and [ReXGlue on this Mac](docs/macos-toolchain-findings.md) |
| `ThirdParty` | ReXGlue. Not part of this project's own code |
