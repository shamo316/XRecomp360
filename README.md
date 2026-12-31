<img src="XRecomp360/Resources/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="128" alt="XRecomp360 icon">

# XRecomp360

**Turn your own Xbox 360 games into PS5 games.** XRecomp360 is a free app for Mac and Windows. You choose the disc image of a game that you own and press Start, and the app makes a `.pkg` for a jailbroken PS5.

It is not an emulator that you load games into. It recompiles the game's code with [ReXGlue](https://github.com/rexglue/rexglue-sdk), so each game becomes a PS5 program of its own. No games are included.

![The first page of the Mac app with two chosen games, made up for this picture](docs/pictures/make-pkg.png)

**This is an experiment.** The games under [Games Compatibility](#games-compatibility) were played on a PS5. Any other game may work, need fixes, or not start.

## What you need

- **A jailbroken PS5** that can install homebrew packages. It was tested on one PS5 with system 13.60.
- **A computer:** a Mac with Apple silicon and macOS 14 or newer, or a PC with Windows 11.
- **Your own copy of the game** as a disc image, a package or a folder.
- **Free space:** about five times the size of the game while it is made.

## Features

- **One button:** choose a game and press Start. The app recompiles it, builds the PS5 program, packs it and checks the `.pkg`.
- **Queue:** choose many games at once. They are made one after another, and a game that fails does not stop the others.
- **Fixes come by themselves:** the app adds known fixes for the exact game, and repairs code that ReXGlue got wrong where it can. For about 100 games it knows a reported problem, and sets what helps or warns.
- **PS5 buttons:** games show cross, circle, square and triangle in place of A, B, X and Y, and L1, R1, L2 and R2 in place of LB, RB, LT and RT, where the app can find their button pictures. A switch turns it off.
- **Picture:** in every game, hold L1 + R1 and press the touchpad, then press R1 for the page **Picture**. You see each change at once, and your choice is kept on the PS5 for each game. It needs a game made with v0.6.1 or later.
  - **Frame generation (experimental):** shows a made picture between two pictures of the game, so a game that runs at 30 looks more like 60. The game itself does not get faster, and it reacts a little later. A game that already shows 60 stays as it is. Choose the kind with ◀ ▶. Mihawk blend comes first: it mixes the two pictures, so nothing tears, but fast things look doubled or soft. Crux2, FSR 3 optical flow and MihawkGen (a small neural network) guess how things moved. They can look sharper, but edges can tear. It is off at first.
  - **Smoother edges:** softens the jagged edges on objects, with FXAA or SMAA. FXAA is on at first.
  - **Sharper picture:** keeps ground and wall textures clear at a distance and at an angle (stronger texture filtering), and scales the game's picture up to your TV more sharply. It doesn't raise the game's own resolution. It is off at first.
- **On-screen keyboard:** a game that asks you to type something, such as the name of your character, shows a keyboard that you use with the controller. It needs a game made with v0.6.1 or later.
- **DualSense triggers:** in every game, hold L1 + R1 and press the touchpad to open a small box, and change it with the D-pad. With "Racing pedals", L2 and R2 push back like the brake and throttle of a car. With "Gun trigger", R2 resists and then gives way. A hit is felt as a short buzz. You set how strong each one is and feel it right away. "Rumble" in the same box makes the controller's normal rumble weaker or stronger, also with the triggers off: 4 is as the game wants it, 0 is off. The triggers are off at first, and your choice is kept on the PS5 for each game. It needs a DualSense and a game made with v0.6.1 or later.
- **Games on several discs** become one `.pkg`, and the DLL files of a game are added too.
- **Small game updates:** the page **Game Updates** changes a game that is already on your PS5, without making and installing the whole `.pkg` again. Turn the PS5 buttons on or off, and get later fixes and new features, by copying one small folder. The game must be made with v0.6.1 or later. See [Small game updates](#small-game-updates).
- **Send to PS5:** copies such an update to your PS5 over your own network, when an FTP program such as NASPkg runs on it.
- **Add-ons (DLC)** that you own go into the same `.pkg` as their game.
- **Your saves stay** when you delete a game and install it again.
- **Name and picture:** the PS5 library shows the game's own name and picture. The picture fills the icon. The switch **Game title on the PS5 home screen icon** writes the title on it as well.
- **Game log:** each game writes a `game.log`. The app can repair some games with it, and you can [send it in](#send-in-a-game-log) so that more games work.
- **Sets itself up:** the app gets the tools it needs with one button. You need no Terminal and no other programs.
- **Clean Up** in Settings removes what finished games leave on your computer. It shows the games and sizes and asks first. Your `.pkg` files stay.
- **Updates in the app:** it tells you about a new version and installs it when you say so.
- **Private:** there is no account. The app goes online only to get its tools and to look for updates, and sends nothing about you or your games. **Send to PS5** connects to the address you enter, and only when you choose it.

**More in the Mac app, for people who want to look deeper**

- Do each step alone, and change the name, app ID and icon of a game.
- **Game Analyzer:** look at the functions, imports and exports of a game, add notes, and write hooks that ReXGlue never overwrites.
- **Compatibility:** see which console functions a game uses, and what ReXGlue has for each.
- Build a Mac program from the game, import a ReXGlue project, and save reports as Markdown or CSV.

## How it works

1. **Read:** the app reads your game and never changes it.
2. **Translate:** ReXGlue turns the Xbox 360 program into new code, and the app adds the fixes it knows.
3. **Build:** the code becomes a PS5 program, with parts that take over graphics, sound, controller and saves from the Xbox 360.
4. **Pack:** the program and the game's files go into one `.pkg`, which is checked. You install it on your PS5 and play.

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

It is new in version 0.5.9 and was tested on one PC. It has the pages Make .pkg, Queue, Logs and Settings.

### Updates

The app looks for a new version when it opens and shows a banner with **Update and Restart**. Nothing is installed before you choose it. A running build is finished first. **Settings > Updates**, on Windows the **Settings** page, has a button to check at once and a switch to turn the check off. The app asks GitHub for the list of versions and sends nothing about you or your games.

## Make a .pkg

1. The app opens on **Make .pkg**. The first time on each computer, choose **Set Up**. On a Mac the app downloads and builds all PS5 tools by itself. It took about 25 minutes in the test and asks for 15 GB of free space. You need no Xcode, Homebrew or Terminal. On Windows it downloads about 115 MB and takes a few minutes. After some updates the page shows **Continue Setup**, which adds only what is new.
2. Choose **Choose Games…** and pick one or more games: disc images, packages or folders. The app shows what it found, and nothing is made yet. If you own add-ons (DLC) of a game, choose **Add…** on its line **Add-ons (DLC)**. Check the list, then press **Start**. The games move to the **Queue** page. The app does the rest there, one game after another, and shows each step.
3. When a step cannot be done, it stops and says why. The next run goes on with what is there. **Cancel** stops the present game, and the ones that wait go on after **Continue**.
4. **Show in Finder**, or **Open Folder** on Windows, shows the finished `.pkg`. Install it on your PS5.

The project gets its name from the file, without additions such as "(USA, Europe) (En,Fr,De)". The icon on the PS5 is the game's own picture. With the switch **Game title on the PS5 home screen icon**, which is off at first, the title stands on it too. A game without a picture always gets its title. To change the icon of a game that is already on your PS5, make its `.pkg` again and install it. The name, app id and icon can be changed on the **PS5 Builder** page of the Mac app. Each game on a console needs its own app id. A game made on both a Mac and a PC gets two, so the PS5 shows it twice, with separate saves. Stay with one computer for each game.

Games that keep A, B, X and Y as small pictures, together in a larger one, or in Flash menus show cross, circle, square and triangle instead, and L1, R1, L2 and R2 where LB, RB, LT and RT stand beside them. Other games look as before. The switch **Show PS5 buttons in place of Xbox buttons**, which each chosen game has on the Make .pkg page, turns this off.

If a game runs too fast on the PS5, choose it again, turn on **Hold at 30 pictures a second** on the Make .pkg page and press Start. If it stopped, **Repair from game.log…** can add a function that ReXGlue had missed, or a setting that helps.

On a Mac the package is in `rexglue/ps5` in the project folder, and so are the unpacked files until the package is ready. They hold your game: keep them to yourself. The package is fake-signed, so it installs only on a console that was opened for homebrew.

More about this:

- [What the button does by itself, what it cannot do, and how to repair a game that stopped on the console](docs/automatic-package.md)
- [What the setup downloads, from where and under which licence](docs/ps5-setup.md). The page also lists it before it starts.

## Small game updates

A whole `.pkg` takes long to make, copy and install, because it holds all files of the game. Most changes only need a new program or new settings, and a small update holds just these. With it you can:

- turn the PS5 buttons or the hold at 30 pictures a second on or off,
- get the fixes that a newer version of XRecomp360 has for your game,
- get new features of later versions, when they are part of the program.

The picture, the DualSense triggers and the rumble need no update. You change them in the game: hold **L1 + R1** and press the **touchpad**. **R1** then opens the page **Picture**.

The page **Game Updates** lists the games that this app made a `.pkg` of. Change a switch there, or use a newer version of the app, and choose **Make Update**. The result is one folder, much smaller than the game.

1. Close the game on the PS5.
2. Start NASPkg or another FTP program on the PS5, choose **Send to PS5** and enter the address it shows. Without a network, use a [USB drive](#with-a-usb-drive).
3. Start the game. A message says which update started.

- Updates are stored in `/data/xrecomp360/updates/` on the PS5. **Send to PS5** sets the permissions by itself. If you copy an update by hand, set its folder and everything in it to **777**.
- The update stays on the PS5, because the game loads it at every start. When you delete its folder, the game starts the program from its `.pkg` again. Your saves are somewhere else and stay.
- A game made before v0.6.1 needs one full `.pkg` first. So does a game whose name, picture, add-ons or game files changed.
- An update only fits a `.pkg` made on the same computer. It holds code made from your game, so keep it to yourself.
- After the update to v0.6.1, press **Continue Setup** once. On Windows, do it before you make a game. On a Mac, you find it on the page **Game Updates** once a finished game is listed there. A game that runs fine with v0.6.0 can stay as it is. To use small updates or the other new parts of v0.6.1 with it, make its `.pkg` once more and install it.

### With a USB drive

**Send to PS5** works only over your network, and a game does not look for updates on a USB drive. The drive can carry the update, and you copy it to the PS5's own storage with a file manager there. This way was not tried on a PS5 yet.

1. Choose **Show in Finder**, or **Open Folder** on Windows, at the finished update. It holds a folder with the app id of the game, such as `PPSA12345`. Copy that whole folder to the USB drive.
2. Close the game on the PS5 and connect the drive.
3. With a file manager on the PS5, copy the `PPSA…` folder into `/data/xrecomp360/updates/`. Make that folder first if it is not there. If there is a `PPSA…` folder of this game already, put the new files into it. Afterwards it looks like this:

   ```
   /data/xrecomp360/updates/PPSA12345/info.bin
   /data/xrecomp360/updates/PPSA12345/update-<number>/update.prx
   /data/xrecomp360/updates/PPSA12345/update-<number>/settings.txt
   /data/xrecomp360/updates/PPSA12345/update-<number>/names.bin
   ```

4. Set the permissions of the `PPSA…` folder and of everything in it to **777**. Without that, the PS5 refuses `update.prx` with the error `0x8002000d`, and the game starts without the update.
5. Start the game. A message says which update started.

## Games Compatibility

Played on one jailbroken PS5 with system 13.60 and Kstuff-NG v1.05. Each result is from the version in the table.

**Does a game stutter, or do graphics look wrong? Close the game and start it again first.** The first start prepares many graphics effects, and later starts are often better.

| Game | Result | Version |
|---|---|---|
| Need for Speed: The Run | Playable | v0.6.1+ |
| Need for Speed: Most Wanted (2012) | Playable | v0.6.1+ |
| Forza Motorsport 4 | Playable | v0.6.0+ |
| Ninja Blade | Playable | v0.6.0+ |
| Banjo-Kazooie: Nuts & Bolts | Playable | v0.6.0+ |
| Tomb Raider (2013) | Playable | v0.6.0+ |
| DiRT 3: Complete Edition | Playable | v0.6.0+ |
| Elder Scrolls V, The - Skyrim | Playable | v0.5.9+ |
| Mass Effect | Playable | v0.5.9+ |
| Call of Duty - Modern Warfare 2 | Playable | v0.5.9+ |
| Bayonetta | Playable | v0.5.9+ |
| Forza Horizon | Playable | v0.5.7+ |
| Half-Life 2: The Orange Box | Playable | v0.5.7+ |
| Portal 2 | Playable | v0.5.7+ |
| Red Dead Redemption | Playable | v0.5.7+ |
| Need for Speed: Most Wanted (2005) | Playable | v0.5.7+ |
| Resident Evil 5 | Playable | v0.5.7+ |
| Halo 3 | Playable | v0.5.6+ |
| Assassin's Creed II | Playable | v0.5.5+ |
| Splinter Cell: Blacklist, two discs | Playable | v0.5.6+ |
| Gears of War | Playable | v0.5.6+ |
| Forza Motorsport 3 | Playable | v0.5.5+ |
| Rainbow Six: Vegas | Playable | v0.5.0+ |
| Batman: Arkham Asylum | Playable | v0.4.2+ |
| N3: Ninety-Nine Nights | Playable | v0.5.5+ |

**Need for Speed: The Run:** on its first start, some buildings or trees can be black or in the wrong place. Close the game and start it again.

No game was played to its end. The first start of a game can take long, about 40 seconds in Halo 3. Later starts are short.

The app adds fixes for some of these games by itself, for exactly the tested release. Batman has fixes for light, shadows and stutter, N3 for its speed, and Batman and Blacklist have PS5 button icons of their own.

Any other game is untested. It has to start from one `default.xex`. For a game on several discs, choose all of them. The app asks for a missing one. Projects with several releases of a game are refused for now.

A game keeps its saves when it is deleted and installed again. They are in the PS5's own saved data and in `/data/xrecomp360/saves`. When a game stops or stutters, [send in its `game.log`](#send-in-a-game-log).

## Send in a game log

**Do you see wrong graphics or stutter? Close the game and start it again first.** The first time something new appears, a game can pause for a moment, because the PS5 prepares its shaders (graphics effects) then. It saves them, so the next time is smoother.

If the problem is still there, it can often be repaired with the game's `game.log`. The same goes for a game that stops. The game writes this file itself.

1. Play until the problem shows, and **leave the game running**. The PS5 only shows the game's folder while the game runs. If it stopped by itself, start it again: `game.log` is then the new run, and `game1.log` is the run before.
2. Connect a computer to the PS5 by FTP, for example with [FileZilla](https://filezilla-project.org). The PS5 needs an FTP payload for that. Any of them works.
3. Copy `/mnt/sandbox/PPSA12345_000/download0/game.log` to the computer, and also `game1.log` if the game stopped. In place of `PPSA12345`, use the ID in the name of the game's `.pkg`.
4. Open a [new issue](../../issues/new) and drag the files into it. A game made with version 0.6.0 or earlier calls the run before `game.log.1`. GitHub does not take that name, so rename it to `game1.log` first. Write down:
   - the game with its region and languages, as in the name of the disc image
   - the version of XRecomp360 that made the `.pkg`, and whether it was on a Mac or on Windows
   - what went wrong and where in the game, with a photo if you have one

**Never attach game files, `.pkg` files, disc images or console keys.**

An issue is public. `game.log` holds the console's graphics and memory details, the name of the game and of its files, the version of the app that made the game, what the game and its threads did, and where a crash happened. The program writes no account name, address or password into it, but a game can add text of its own, so look through the file first. A photo of the screen can show your account name.

## Future plans

- **More Xbox 360 games**, with the help of the game logs that people send in.
- **Original Xbox games:** we want to look into them once Xbox 360 games work well. Nothing is built yet, so this is an idea and not a promise.
- **Starting a built game from the Mac app**, to try it before it goes to the PS5.

More is in the [roadmap](docs/roadmap.md).

## Your files

The app only reads the original game files. It refuses to put project data or output inside the game folder. XRecomp360 itself does not decrypt anything or get around copy protection. Reading the executable is done by ReXGlue.

| What | Where |
|---|---|
| Projects, unless you choose another folder | `~/XRecomp360 Projects` |
| Project list, and ReXGlue in `SDKs` | `~/Library/Application Support/RecompStudio` |
| CMake and Ninja, if the app downloaded them | `Tools` in the same folder |
| PS5 build tools with their Linux system | `~/Library/XRecomp360`. **Remove…** on the PS5 Builder page deletes it |
| Helper that reads executables, for an SDK that did not come with the app | `Helpers` in `~/Library/Application Support/RecompStudio` |
| Generated code, hooks and builds | `rexglue` in the project folder |
| Unpacked game, PS5 program and packages | `rexglue/ps5` in the project folder |
| Files from before a change for several releases | `backups` in the project folder |
| Log of each tool run | `logs` in the project folder |
| Logs | `~/Library/Logs/RecompStudio` |
| Windows: finished packages | `Documents\XRecomp360`, or the folder chosen in Settings |
| Windows: tools, projects and logs | `%LOCALAPPDATA%\XRecomp360`. Uninstalling asks whether they should go too |

## Folders

| Folder | Contents |
|---|---|
| `XRecomp360/Models`, `Services` | The core, with no interface code. Built and tested as a Swift package |
| `XRecomp360/App`, `ViewModels`, `Views` | The app |
| `XRecomp360/SDKData` | Export lists of ReXGlue, its change for the Mac, the list of PS5 areas, game profiles, licences and the source of the helper |
| `windows` | The Windows app and its installer |
| `Tests` | Core and interface tests |
| `tools/make_mac_sdk.sh` | Builds the Mac package of ReXGlue that the app carries |
| `tools/static-prototype` | Linux test that links ReXGlue into one program. Not for a console |
| `tools/ps5-check` | Checks of the PS5 compiler and library with a prototype. The setup itself is in `XRecomp360/SDKData/ps5-setup` |
| `xrecomp360-ps5-runtime` | Separate folder for PS5 code. Holds two console test programs |
| `docs` | [Building the app](docs/building.md), [design](docs/architecture.md), [roadmap](docs/roadmap.md), [dependencies](docs/dependencies.md) and [ReXGlue on this Mac](docs/macos-toolchain-findings.md) |
| `ThirdParty` | ReXGlue. Not part of this project's own code |

## Licence

Copyright (C) 2026 XRecomp360 contributors

XRecomp360 is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License](LICENSE), version 3 or, at your option, any later version. It comes without any warranty. The parts from others keep their own licences, see [Credits](#credits).

## Disclaimer

XRecomp360 is not affiliated with nor endorsed by Microsoft, Xbox, Sony or PlayStation. It is an independent project created for educational and development purposes. All trademarks and copyrights belong to their respective owners.

This project is not intended to promote piracy nor unauthorized use of copyrighted material. Any misuse of this software to endorse or enable this type of activity is strictly prohibited.

## Credits

XRecomp360 stands on the work of many others. Thank you.

**Inside the app**

- [ReXGlue](https://github.com/rexglue/rexglue-sdk) by Tom Clay and contributors turns the Xbox 360 game into a new program and runs it. BSD-3-Clause, its tool `rexglue` GPL-2.0-or-later.
- [Xenia](https://github.com/xenia-project/xenia) by Ben Vanik and contributors is the emulator that ReXGlue builds on. BSD-3-Clause.
- [PS5 Button Icons and Controls](https://zacksly.itch.io) by Zacksly are the PS5 buttons shown in games. Licensed under [CC BY 3.0](http://creativecommons.org/licenses/by/3.0/). They were changed for this app.
- [FidelityFX Super Resolution 1.0](https://github.com/GPUOpen-Effects/FidelityFX-FSR) by AMD is the way "Sharper picture" enlarges a game's picture. MIT.
- FXAA 3.11 by NVIDIA, as Xenia and ReXGlue bring it, is one of the two ways "Smoother edges" smooths a game's picture. BSD.
- SMAA by Jorge Jimenez, Jose I. Echevarria, Belen Masia, Fernando Navarro and Diego Gutierrez ([source](https://github.com/iryoku/smaa)) is the other one. MIT. Its shaders for Vulkan are from OGBox by Press5elect.
- Frame generation is Crux2 by Press5elect, from [OGBox by Press5elect](https://github.com/Press5elect/OGBox) with changes from [PSGopher by Press5elect](https://github.com/Press5elect/PSGopher). GPL-3.0-or-later, with the added term that these names are kept. The optical flow in it is that of FSR 3 from [AMD's FidelityFX SDK](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK). MIT.
- [MihawkGen](https://github.com/mihawk-99/PS5_MihawkGen) by Mihawk is the frame generation with a neural network, and the blend. GPL-3.0-or-later.
- [Sparkle](https://github.com/sparkle-project/Sparkle) by Andy Matuschak and contributors updates the app. MIT.
- [N3 Recompiled](https://github.com/Tzeentchnet/N3-Ninety-Nine-Nights-Recomp) by Tzeentchnet is the source of known fixes for N3. BSD-3-Clause.
- [Xenia Canary's game reports](https://github.com/xenia-canary/game-compatibility) are the source of the known problems of games. Only facts were taken. BSD-3-Clause.

The licence texts of ReXGlue, Xenia (in the one of ReXGlue), the button icons, FidelityFX Super Resolution, FXAA, SMAA, the frame generation, Sparkle and N3 Recompiled are in [`XRecomp360/SDKData/licences`](XRecomp360/SDKData/licences) and in the app.

**Downloaded by Set Up**

On Windows, the first three and LLVM are already in the installer.

- [PS5 payload SDK](https://github.com/ps5-payload-dev/sdk) by John Törnblom and contributors builds PS5 programs. GPL-3.0-or-later. One changed file of it is in `xrecomp360-ps5-runtime`.
- [PS5_Mesa](https://github.com/mihawk-99/PS5_Mesa) by Mihawk-99, based on [Mesa](https://mesa3d.org), is the graphics driver. Mostly MIT.
- [PS5_Vulkan](https://github.com/mihawk-99/PS5_Vulkan) by Mihawk-99 turns a program into the form that the PS5 starts. GPL-3.0-or-later.
- [PS5 UltraPack](https://github.com/knutwurst/ps5-ultrapack) by knutwurst makes the `.pkg`. GPL-3.0-or-later.
- [Packwright](https://github.com/itsmemac/Packwright) by itsmemac checks the `.pkg`. GPL-3.0.
- [ps5-native-app-boilerplate](https://github.com/mpereiraesaa/ps5-native-app-boilerplate) by BlackBearReloaded turns a program into a small game update. GPL-3.0-or-later.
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
