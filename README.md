<img src="RecompStudio/Resources/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="128" alt="XRecomp360 icon">

# XRecomp360

An app for Mac and Windows that makes a PS5 `.pkg` from your own copy of an Xbox 360 game, for a jailbroken PS5. It recompiles the game with [ReXGlue](https://github.com/rexglue/rexglue-sdk), builds the PS5 program and packs it, with one button. In the Mac app each step can also be done alone, with tools to look into a game, fix it, and build a Mac program from it.

**This is an experiment. A `.pkg` that was made is not yet a game that works: many games will need fixes of their own.** What was played so far is under [Games](#games).

## Install

### Mac

You need a Mac with **Apple silicon** and macOS 14 or newer. Intel Macs do not work.

1. Download the `.dmg` from [Releases](../../releases/latest).
2. Open it and drag **XRecomp360** to **Applications**.
3. Open the app. It has no Apple signature, so macOS blocks the first start. Allow it with **Open Anyway** under **System Settings > Privacy & Security**.

It was built and tested on macOS 27.3, M2 Pro and M5.

### Windows

You need **Windows 11** with an Intel or AMD processor, 16 GB of memory and about 40 GB of free space. It needs no Linux, no administrator and no restart.

1. Download `XRecomp360-v…-Win.exe` from [Releases](../../releases/latest) and open it.
2. Windows warns that it protected your PC, because the app has no signature of a company. Choose **More info**, then **Run anyway**.
3. Open **XRecomp360** from the Start menu.

It is new in version 0.5.8 and was tested on one PC. It has the pages Make .pkg, Queue, Logs and Setup.

### Updates

The app looks for a new version when it opens and shows a banner with **Update and Restart**. Nothing is installed before you choose it. A running build is finished first. **Settings > Updates**, or **Setup** on Windows, has a button to check at once and a switch to turn the check off. The app asks GitHub for the list of versions and sends nothing about you or your games.

## Make a .pkg

1. The app opens on **Make .pkg**. The first time on each computer, choose **Set Up**. On a Mac the app downloads and builds all PS5 tools by itself. It took about 25 minutes in the test and asks for 15 GB of free space. You need no Xcode, Homebrew or Terminal. On Windows it downloads about 115 MB and takes a few minutes. After some updates the page shows **Continue Setup**, which adds only what is new.
2. Choose **Choose Games…** and pick one or more games: disc images, packages or folders. The app shows what it found, and nothing is made yet. Check the list, then press **Start**. The games move to the **Queue** page. The app does the rest there, one game after another, and shows each step.
3. When a step cannot be done, it stops and says why. The next run goes on with what is there. **Cancel** stops the present game, and the ones that wait go on after **Continue**.
4. **Show in Finder**, or **Open Folder** on Windows, shows the finished `.pkg`. Install it on your PS5.

The project gets its name from the file, without additions such as "(USA, Europe) (En,Fr,De)". The picture in the PS5 library is made from the game's own picture and that name. The name, app id and icon can be changed on the **PS5 Builder** page of the Mac app. Each game on a console needs its own app id. A game made on both a Mac and a PC gets two, so the PS5 shows it twice, with separate saves. Stay with one computer for each game.

Games that keep A, B, X and Y as small pictures, or together in a larger one, show cross, circle, square and triangle instead. Other games look as before. The switch **Show PS5 buttons in place of A, B, X and Y**, which each chosen game has on the Make .pkg page, turns this off.

If a game runs too fast on the PS5, choose it again, turn on **Hold at 30 pictures a second** on the Make .pkg page and press Start. If it stopped, **Repair from game.log…** can add a function that ReXGlue had missed, or a setting that helps.

On a Mac the package is in `rexglue/ps5` in the project folder, and so are the unpacked files until the package is ready. They hold your game: keep them to yourself. The package is fake-signed, so it installs only on a console that was opened for homebrew. Plan free space for about five times the size of the game.

More about this:

- [What the button does by itself, what it cannot do, and how to repair a game that stopped on the console](docs/automatic-package.md)
- [What the setup downloads, from where and under which licence](docs/ps5-setup.md). The page also lists it before it starts.

## Games Compatibility

Played on one jailbroken PS5 with system 13.60 and Kstuff-NG v1.05. Each result is from the version in the table:

| Game | Result | Version |
|---|---|---|
| Elder Scrolls V, The - Skyrim | Playable | v0.5.8+ |
| Mass Effect | Playable, saving fails in the first mission | v0.5.8+ |
| Call of Duty - Modern Warfare 2 | Playable | v0.5.8+ |
| Bayonetta | Playable | v0.5.8+ |
| Forza Horizon | Playable | v0.5.7+ |
| Half-Life 2: The Orange Box | Playable | v0.5.7+ |
| Portal 2 | Playable | v0.5.7+ |
| Red Dead Redemption | Playable | v0.5.7+ |
| Need for Speed: Most Wanted | Playable | v0.5.7+ |
| Resident Evil 5 | Playable | v0.5.7+ |
| Halo 3 | Playable | v0.5.6+ |
| Assassin's Creed II | Playable | v0.5.5+ |
| Splinter Cell: Blacklist, two discs | Playable | v0.5.6+ |
| Gears of War | Playable | v0.5.6+ |
| Forza Motorsport 3 | Playable | v0.5.5+ |
| Rainbow Six: Vegas | Playable | v0.5.0+ |
| Batman: Arkham Asylum | Playable | v0.4.2+ |
| N3: Ninety-Nine Nights | Playable | v0.5.5+ |

No game was played to its end. Known problems with version 0.5.8: in Mass Effect the game could be saved at first, but not in the first mission. Halo 3 shows a black screen for 5 to 15 seconds at its start, then plays well.

The app adds fixes for some of these games by itself, for exactly the tested release. Batman has fixes for light, shadows and stutter, N3 for its speed, and Batman and Blacklist have PS5 button icons of their own.

Any other game is untested. It may work, need fixes, or not start. It has to start from one `default.xex`. The DLL files of a game are added by themselves. For a game on several discs, choose all of them. The app asks for a missing one. For about 100 games it knows a reported problem, and sets what helps or warns. Projects with several releases are refused for now.

A game keeps its saves when it is deleted and installed again. They are in the PS5's own saved data and in `/data/xrecomp360/saves`. When a game stops or stutters, [send in its `game.log`](#send-in-a-game-log).

## Send in a game log

A game that stops, stutters or looks wrong can often be repaired with its `game.log`. The game writes this file itself.

1. Play until the problem shows, and **leave the game running**. The PS5 only shows the game's folder while the game runs. If it stopped by itself, start it again: `game.log` is then the new run, and `game.log.1` is the run before.
2. Connect a computer to the PS5 by FTP, for example with [FileZilla](https://filezilla-project.org). The PS5 needs an FTP payload for that. Any of them works.
3. Copy `/mnt/sandbox/PPSA12345_000/download0/game.log` to the computer, and also `game.log.1` if the game stopped. In place of `PPSA12345`, use the ID in the name of the game's `.pkg`.
4. Open a [new issue](../../issues/new) and drag the files into it. GitHub does not take a file that ends in `.1`, so rename that one first, for example to `before.log`. Write down:
   - the game with its region and languages, as in the name of the disc image
   - the version of XRecomp360 that made the `.pkg`, and whether it was on a Mac or on Windows
   - what went wrong and where in the game, with a photo if you have one

**Never attach game files, `.pkg` files, disc images or console keys.**

An issue is public. `game.log` holds the console's graphics and memory details, the names of the game's files, the version of the app that made the game, what the game and its threads did, and where a crash happened. The program writes no account name, address or password into it, but a game can add text of its own, so look through the file first. A photo of the screen can show your account name.

## What works

This is the list of the Mac app. The Windows app has Make .pkg, Queue, updates and logs, and makes the same `.pkg` files.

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
| Windows: finished packages | `Documents\XRecomp360`, or the folder chosen in Setup |
| Windows: tools, projects and logs | `%LOCALAPPDATA%\XRecomp360`. Uninstalling asks whether they should go too |

## Folders

| Folder | Contents |
|---|---|
| `RecompStudio/Models`, `Services` | The core, with no interface code. Built and tested as a Swift package |
| `RecompStudio/App`, `ViewModels`, `Views` | The app |
| `RecompStudio/SDKData` | Export lists of ReXGlue, its change for the Mac, the list of PS5 areas, game profiles, licences and the source of the helper |
| `windows` | The Windows app and its installer |
| `Tests` | Core and interface tests |
| `tools/make_mac_sdk.sh` | Builds the Mac package of ReXGlue that the app carries |
| `tools/static-prototype` | Linux test that links ReXGlue into one program. Not for a console |
| `tools/ps5-check` | Checks of the PS5 compiler and library with a prototype. The setup itself is in `RecompStudio/SDKData/ps5-setup` |
| `recompstudio-ps5-runtime` | Separate folder for PS5 code. Holds two console test programs |
| `docs` | [Building the app](docs/building.md), [design](docs/architecture.md), [roadmap](docs/roadmap.md), [dependencies](docs/dependencies.md) and [ReXGlue on this Mac](docs/macos-toolchain-findings.md) |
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

On Windows, the first three and LLVM are already in the installer.

- [PS5 payload SDK](https://github.com/ps5-payload-dev/sdk) by John Törnblom and contributors builds PS5 programs. GPL-3.0-or-later. One changed file of it is in `recompstudio-ps5-runtime`.
- [PS5_Mesa](https://github.com/mihawk-99/PS5_Mesa) by Mihawk-99, based on [Mesa](https://mesa3d.org), is the graphics driver. Mostly MIT.
- [PS5_Vulkan](https://github.com/mihawk-99/PS5_Vulkan) by Mihawk-99 turns a program into the form that the PS5 starts. GPL-3.0-or-later.
- [PS5 UltraPack](https://github.com/knutwurst/ps5-ultrapack) by knutwurst makes the `.pkg`. GPL-3.0-or-later.
- [Packwright](https://github.com/itsmemac/Packwright) by itsmemac checks the `.pkg`. GPL-3.0.
- [LLVM](https://github.com/llvm/llvm-project), [Lima](https://github.com/lima-vm/lima), [Meson](https://github.com/mesonbuild/meson) and [Ubuntu](https://ubuntu.com) are the build tools.

**Only in the Windows app**

- [Python](https://www.python.org) (PSF-2.0) and [Pillow](https://github.com/python-pillow/Pillow) (MIT-CMU) run it.
- [WebView2](https://www.nuget.org/packages/Microsoft.Web.WebView2) by Microsoft shows its window. BSD-3-Clause.
- [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) by Martin Storsjö built its programs. Apache-2.0 with LLVM exception.
- [Inno Setup](https://github.com/jrsoftware/issrc) by Jordan Russell and Martijn Laan made the installer. Inno Setup License.

**Read for facts and ideas, no code copied**

- [SDL for PS5](https://github.com/ps5-payload-dev/SDL): sound and controller.
- [AnyPS5](https://github.com/boykopovar/AnyPS5), [SharpEmu](https://github.com/sharpemu/sharpemu) and [KytyPS5](https://github.com/KytyPS5/KytyPS5): PS5 saves.
- [XPS360](https://github.com/ZiZc3/XPS360), [TrinityX360](https://github.com/grzegorz2047/TrinityX360) and [XeniOS](https://github.com/xenios-jp/XeniOS): graphics and speed.
- [gta4-ps5](https://github.com/elripalda/gta4-ps5) by elripalda and [mp3-ps5](https://github.com/ChaosTheory1075/mp3-ps5) by ChaosTheory1075: how recompiled games run on a PS5.

None of these projects made or endorses XRecomp360.
