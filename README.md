<img src="RecompStudio/Resources/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="128" alt="XRecomp360 icon">

# XRecomp360

A Mac app that makes a PS5 `.pkg` from your own copy of an Xbox 360 game, for a jailbroken PS5. It recompiles the game with [ReXGlue](https://github.com/rexglue/rexglue-sdk), builds the PS5 program and packs it, with one button. Each step can also be done alone, with tools to look into a game, fix it, and build a Mac program from it.

**This is an experiment. A `.pkg` that was made is not yet a game that works: many games will need fixes of their own.** What was played so far is under [Games](#games).

## Install

You need a Mac with **Apple silicon** and macOS 14 or newer. Intel Macs do not work.

1. Download the `.dmg` from [Releases](../../releases/latest).
2. Open it and drag **XRecomp360** to **Applications**.
3. Open the app. It has no Apple signature, so macOS blocks the first start. Allow it with **Open Anyway** under **System Settings > Privacy & Security**.

It was built and tested on macOS 27.3, M2 Pro and M5.

From version 0.3.0 on, the app looks for a new version when it opens and shows a banner with **Update and Restart**. Nothing is installed before you choose it. A running build is finished first. **Settings > Updates** has a button to check at once and a switch to turn the check off. The app asks GitHub for the list of versions and sends nothing about you or your games.

## Make a .pkg

1. The app opens on **Make .pkg**. The first time on each Mac, choose **Set Up**. The app downloads and builds all PS5 tools by itself. It took about 25 minutes in the test and asks for 15 GB of free space. You need no Xcode, Homebrew or Terminal. After some updates the page shows **Continue Setup**, which adds only what is new.
2. Choose **Choose Games…** and pick one or more games: disc images, packages or folders. The app shows what it found, and nothing is made yet. Check the list, then press **Start**. The games move to the **Queue** page. The app does the rest there, one game after another, and shows each step.
3. When a step cannot be done, it stops and says why. The next run goes on with what is there. **Cancel** stops the present game, and the ones that wait go on after **Continue**.
4. **Show in Finder** shows the finished `.pkg`. Install it on your PS5.

The project gets its name from the file, without additions such as "(USA, Europe) (En,Fr,De)". The picture in the PS5 library is made from the game's own picture and that name. The name, app id and icon can be changed on the **PS5 Builder** page. Each game on a console needs its own app id.

Games that keep A, B, X and Y as small pictures, or together in a larger one, show cross, circle, square and triangle instead. Other games look as before. The switch **Show PS5 buttons in place of A, B, X and Y**, which each chosen game has on the Make .pkg page, turns this off.

If a game runs too fast on the PS5, choose it again, turn on **Hold at 30 pictures a second** on the Make .pkg page and press Start. If it stopped, **Repair from game.log…** can add a function that ReXGlue had missed, or a setting that helps.

The package is in `rexglue/ps5` in the project folder, and so are the unpacked files until the package is ready. They hold your game: keep them to yourself. The package is fake-signed, so it installs only on a console that was opened for homebrew. Plan free space for about five times the size of the game.

More about this:

- [What the button does by itself, what it cannot do, and how to repair a game that stopped on the console](docs/automatic-package.md)
- [What the setup downloads, from where and under which licence](docs/ps5-setup.md). The page also lists it before it starts.

## Games

Played on one jailbroken PS5 with system 13.60. Each result is from the version in the table:

| Game | Result | Version |
|---|---|---|
| Halo 3 | Plays without crashes, also after a skipped cutscene. Much smoother than with 0.5.3, short hitches are left | 0.5.4 |
| Assassin's Creed II | Plays without crashes. Its lights are right. Much smoother than with 0.5.3, short hitches are left | 0.5.4 |
| Splinter Cell: Blacklist, two discs | Plays well, but a little darker than it should be. It changed its disc with 0.4.4, but disc 2 in the middle of the game was not reached | 0.5.5 |
| Gears of War | Plays well, but it is too dark and some textures are missing | 0.5.5 |
| Forza Motorsport 3 | Races without crashes, and the track no longer flickers. The shadow around the car is a box, which is wrong | 0.5.4 |
| Rainbow Six: Vegas | Runs without problems | 0.5.0 |
| Batman: Arkham Asylum | Runs without problems | 0.4.2 |
| N3: Ninety-Nine Nights | Finished the first mission, saved and loaded | An early build |

No game was played to its end. All games that were tried with version 0.5.5 played well. It also has a repair for the shadow in Forza Motorsport 3, which is not confirmed on a PS5 yet. The dark pictures of Gears of War and Splinter Cell: Blacklist are worked on for the next version.

The app adds fixes for some of these games by itself, for exactly the tested release. Batman has fixes for light, shadows and stutter, N3 for its speed, and Batman and Blacklist have PS5 button icons of their own.

Any other game is untested. It may work, need fixes, or not start. It has to start from one `default.xex`. The DLL files of a game are added by themselves. For a game on several discs, choose all of them. The app asks for a missing one. For about 100 games it knows a reported problem, and sets what helps or warns. Projects with several releases are refused for now.

A game keeps its saves when it is deleted and installed again. They are in the PS5's own saved data and in `/data/xrecomp360/saves`. When a game stops or stutters, its `game.log` helps to find the cause.

## From a game to a Mac program

1. Create a project and choose the game: a folder, a package or a disc image.
2. Open **Recompiler** and choose **Set Up** to see the ReXGlue version. The app carries it and unpacks it by itself. You can also use a copy you already have.
3. Choose **Create**, then **Generate**, then **Build**. The output, problems and history are at the bottom of the page.
4. Open **Game Analyzer** and **Compatibility** to see the functions and what is missing.

Building a Mac program also needs CMake, Ninja and Apple's compiler. The Recompiler page downloads the first two when they are missing. The compiler comes with Xcode 26 or newer. A PS5 package needs none of these.

## What works

- **Projects:** a new project starts with the game, which gives it a name that can be changed. Create, edit, search, make active, remove from the list, and open again from its folder. **Free Up Space** removes unpacked games that a finished `.pkg` holds. Each project keeps its own data.
- **Game files:** a folder with an executable, a package (STFS or SVOD) or a disc image (GDFX). The app recognises them by their first bytes.
- **Import:** reads an existing ReXGlue project and does not change it.
- **Checks:** the size, date and SHA-256 of the executable, and a warning when it changes or goes missing. Packages and disc images are compared by size and date only.
- **Recompiler:** sets up ReXGlue, creates its project, generates code and builds it. It shows the real output, stops on Cancel, and keeps a log and history of every run.
- **Game Analyzer:** title ID, sections, imports and exports, and a searchable table of all functions with their real status. You can add notes, record tests, and create hooks that ReXGlue never overwrites.
- **Compatibility:** twelve categories, from the Xbox kernel to system timing, with the console functions a game uses and what the SDK has for each. Nothing is shown as tested without a recorded test.
- **Hints, profiles, releases and modules:** tell ReXGlue where a function starts, share what you know about one exact release, and keep several releases or DLL modules in one project.
- **Reports:** analysis and missing functions, as Markdown or CSV. They hold names, addresses and counts, and no game code.
- **Make .pkg:** the first page. It sets up the PS5 tools once, and then goes from a game to a checked `.pkg` with one button.
- **Queue:** the game that is being made, the ones that wait, and the finished ones.
- **PS5 Builder:** the same work one step at a time: unpacks the game, builds the PS5 program, and packs and checks the `.pkg`. It also shows which build tools are present, and which of 18 areas of the PS5 runtime were tested on a console.
- **Logs and Settings:** search, filter and copy the log. Choose the theme, the default project folder and what is recorded.

## What is not built yet

| Section | Phase |
|---|---|
| Runtime: starting a built game from the app | Later |
| PS5 programs from several releases | Later |

Runtime is in the sidebar, marked "Later", and has no controls. Details are in [docs/roadmap.md](docs/roadmap.md).

## Your files

The app only reads the original game files. It refuses to put project data or output inside the game folder. XRecomp360 itself does not decrypt anything or get around copy protection. Reading the executable is done by ReXGlue.

| What | Where |
|---|---|
| Projects, unless you choose another folder | `~/RecompStudio Projects` |
| Project list, and ReXGlue in `SDKs` | `~/Library/Application Support/RecompStudio` |
| CMake and Ninja, if the app downloaded them | `Tools` in the same folder |
| PS5 build tools with their Linux system | `~/Library/XRecomp360`. **Remove…** on the PS5 Builder page deletes it |
| Helper that reads executables, for an SDK that did not come with the app | `Helpers` in `~/Library/Application Support/RecompStudio` |
| Generated code, hooks and builds | `rexglue` in the project folder |
| Unpacked game, PS5 program and packages | `rexglue/ps5` in the project folder |
| Files from before a change for several releases | `backups` in the project folder |
| Log of each tool run | `logs` in the project folder |
| Logs | `~/Library/Logs/RecompStudio` |

## Build the app from source

You need Xcode with Swift 6. It was built only with Xcode 27.3. Open `RecompStudio.xcodeproj` in Xcode and press Run, or build it in Terminal:

```bash
tools/build.sh Release
```

```bash
open "DerivedData/Build/Products/Release/XRecomp360.app"
```

An app that is still in the folder it was built in uses the PS5 tools in `ThirdParty`, when they are there. Other folders can be chosen on the **PS5 Builder** page, under Build Tools and PS5 Backend.

To make the disk image for a release from the committed code:

```bash
tools/release.sh
```

It builds in a neutral folder, stops when the app holds a name or path of this Mac, and writes `releases/XRecomp360-V<version>.dmg` and `releases/appcast.xml`. It publishes nothing. A GitHub release with the tag `V<version>` needs both files, because the app finds updates through `appcast.xml` of the latest release. [How updates work](docs/updates.md). The version is `MARKETING_VERSION` in the Xcode project. Each release also raises `CURRENT_PROJECT_VERSION`.

## Tests

```bash
swift test
```

```bash
tools/uitest.sh
```

The second one opens the app and controls the mouse and keyboard for about six minutes. Its files are made up and are deleted afterwards. Some core tests need ReXGlue in `ThirdParty` and are skipped without it. Results: [Phase 1](docs/phase-1-results.md), [Phase 2](docs/phase-2-results.md), [Phase 3](docs/phase-3-results.md), [Phase 4](docs/phase-4-results.md).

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
| `RecompStudio/SDKData` | Export lists of ReXGlue, its change for the Mac, the list of PS5 areas, game profiles, licences and the source of the helper |
| `Tests` | Core and interface tests |
| `tools/make_mac_sdk.sh` | Builds the Mac package of ReXGlue that the app carries |
| `tools/static-prototype` | Linux test that links ReXGlue into one program. Not for a console |
| `tools/ps5-check` | Checks of the PS5 compiler and library with a prototype. The setup itself is in `RecompStudio/SDKData/ps5-setup` |
| `recompstudio-ps5-runtime` | Separate folder for PS5 code. Holds two console test programs |
| `docs` | [Design](docs/architecture.md), [roadmap](docs/roadmap.md), [dependencies](docs/dependencies.md) and [ReXGlue on this Mac](docs/macos-toolchain-findings.md) |
| `ThirdParty` | ReXGlue. Not part of this project's own code |

## Licence

Copyright (C) 2026 XRecomp360 contributors

XRecomp360 is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License](LICENSE), version 3 or, at your option, any later version. It comes without any warranty. The parts from others keep their own licences, see [Credits](#credits).

## Credits

XRecomp360 stands on the work of many others. Thank you.

**Inside the app**

- [ReXGlue](https://github.com/rexglue/rexglue-sdk) by Tom Clay and contributors turns the Xbox 360 game into a new program and runs it. BSD-3-Clause, its tool `rexglue` GPL-2.0-or-later.
- [Xenia](https://github.com/xenia-project/xenia) by Ben Vanik and contributors is the emulator that ReXGlue builds on. BSD-3-Clause.
- [PS5 Button Icons and Controls](https://zacksly.itch.io) by Zacksly are the PS5 buttons shown in games. Licensed under [CC BY 3.0](http://creativecommons.org/licenses/by/3.0/). They were changed for this app.
- [Sparkle](https://github.com/sparkle-project/Sparkle) by Andy Matuschak and contributors updates the app. MIT.
- [N3 Recompiled](https://github.com/Tzeentchnet/N3-Ninety-Nine-Nights-Recomp) by Tzeentchnet is the source of known fixes for N3. BSD-3-Clause.
- [Xenia Canary's game reports](https://github.com/xenia-canary/game-compatibility) are the source of the known problems of games. Only facts were taken. BSD-3-Clause.

The licence texts of the first five (Xenia's is in the one of ReXGlue) are in [`RecompStudio/SDKData/licences`](RecompStudio/SDKData/licences) and in the app.

**Downloaded by Set Up**

- [PS5 payload SDK](https://github.com/ps5-payload-dev/sdk) by John Törnblom and contributors builds PS5 programs. GPL-3.0-or-later. One changed file of it is in `recompstudio-ps5-runtime`.
- [PS5_Mesa](https://github.com/mihawk-99/PS5_Mesa) by Mihawk-99, based on [Mesa](https://mesa3d.org), is the graphics driver. Mostly MIT.
- [PS5_Vulkan](https://github.com/mihawk-99/PS5_Vulkan) by Mihawk-99 turns a program into the form that the PS5 starts. GPL-3.0-or-later.
- [PS5 UltraPack](https://github.com/knutwurst/ps5-ultrapack) by knutwurst makes the `.pkg`. GPL-3.0-or-later.
- [Packwright](https://github.com/itsmemac/Packwright) by itsmemac checks the `.pkg`. GPL-3.0.
- [LLVM](https://github.com/llvm/llvm-project), [Lima](https://github.com/lima-vm/lima), [Meson](https://github.com/mesonbuild/meson) and [Ubuntu](https://ubuntu.com) are the build tools.

**Read for facts and ideas, no code copied**

- [SDL for PS5](https://github.com/ps5-payload-dev/SDL): sound and controller.
- [AnyPS5](https://github.com/boykopovar/AnyPS5), [SharpEmu](https://github.com/sharpemu/sharpemu) and [KytyPS5](https://github.com/KytyPS5/KytyPS5): PS5 saves.
- [XPS360](https://github.com/ZiZc3/XPS360), [TrinityX360](https://github.com/grzegorz2047/TrinityX360) and [XeniOS](https://github.com/xenios-jp/XeniOS): graphics and speed.
- [gta4-ps5](https://github.com/elripalda/gta4-ps5) by elripalda and [mp3-ps5](https://github.com/ChaosTheory1075/mp3-ps5) by ChaosTheory1075: how recompiled games run on a PS5.

None of these projects made or endorses XRecomp360.
