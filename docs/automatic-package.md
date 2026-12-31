# From a game to a .pkg

The buttons for this are on the page **Make .pkg**, on which the app opens. The pages under **Step by Step** in the sidebar do the same work one step at a time. That group is closed when the app starts, and its arrow opens it.

`Services/ReXGlue/AutomaticPackager.swift` runs the same steps as the pages, one after the other. It never writes code that ReXGlue calls wrong, and it checks that each repair worked.

## What it does by itself

| Situation | What the app does |
|---|---|
| New game | Makes the project, names it after the file without additions such as "(USA, Europe) (En,Fr)", picks an app id, reads the executable |
| No icon was chosen | Draws the picture for the PS5 library from the game's own picture, and with the project's name when its switch is on, see below |
| A game with a profile in the app (`SDKData/profiles`) | Adds its function hints and its fixes, only for exactly the same code and a tested ReXGlue version. Own hooks of the project stay |
| A game in the list of known problems (`SDKData/known-problems.json`) | Writes the setting that helps to `settings.txt`, or warns about Kinect and an installation on the hard disk. See below |
| A game changes between fibers, which are several stacks in one thread | Finds the game's own functions for that and tells ReXGlue to use its versions, in `[shim]`. The game's SwitchToFiber cannot be recompiled, and the game would stop there |
| A game leaves several functions at once with its own setjmp and longjmp, for example after an error in a picture | Finds both functions and tells ReXGlue, in `setjmp_address` and `longjmp_address`. Without this the game goes on with wrong values and crashes. Forza Motorsport 3 did this when a cut scene was skipped |
| ReXGlue reports a branch to a place in no function | Adds a function start there and generates again. If there turns out to be no code, it takes the hint back and stops |
| ReXGlue takes a small function for a part of the one in front of it, and only a pointer leads to it. It does not report this, and the game stops when it calls the function | Looks for pointers to such places in the executable and compares them with ReXGlue's functions. It adds the missing ones and generates again. If the code does not work out with them, it is made without them |
| ReXGlue ends a function too early. It does not report this, and the compiler fails much later | Finds jumps out of a function right after code generation, and lets the function go on to the start of the next one |
| The build stops without an error in the code | Tries once more. What was compiled is kept |
| Another build uses the Linux system | Waits for it, and leaves the system on for it afterwards |
| The `.pkg` is made and has passed its check | Removes the unpacked game, see below |
| The game is still unpacked, for example after a failed build | Uses the files again, unless the image changed. A game folder is always copied again |

The tools for this come from the setup on the same page, see [ps5-setup.md](ps5-setup.md).

## The file name

A package is called `[Game name]-[X360]-[PPSA id].pkg`, such as `[Example Game - Part Two]-[X360]-[PPSA90123].pkg`, with the PS5 name of the project. Characters that a FAT or exFAT drive refuses are replaced or left out, square brackets in the name become round ones, and a very long name is cut. Only the file has this name. The content ID inside, by which the console knows the game and its saves, does not change.

The app remembers the app id of each game, also when its project is removed from the list or is on a disk that is not connected. A new project of that game gets the same app id, so the PS5 puts it in place of the earlier one. The game is recognised by what its executable says, and before that was read by the same unchanged file. While a project with that app id is in the list and can be read, another project of the game gets its own, so a game can still be there twice. Projects that exist keep the app id they have.

A new package takes the place of the older one of the same app id, also when that has another name or one from version 0.4.1 or earlier.

## The version number

The number of a package says which version of XRecomp360 made the game. The PS5 and programs that list packages show it. It is the `contentVersion` in `sce_sys/param.json`, always in the form `AA.BBB.CCC`:

| Part | What it is | v0.6.1 |
|---|---|---|
| `AA` | 1 and the first part of the app's version | `01` |
| `BBB` | The second part | `006` |
| `CCC` | 100 times the third part, and how often the game was made again | `100`, then `101` |

- The number of a game always rises, because an update for the PS5 needs a higher one than the game it is for. When the number of this app version would not be higher, the game gets its last number and one more. This is also how the hundred packages of one version count, how it goes on after 99, and what an older app does.
- The versions from `x.y.9` on share the numbers from 900. The app shows the exact version next to the number.
- Only a package that was finished and checked counts.
- The last number is kept in the project and, by app id, also in the list of the app, so it goes on when a project was removed and the game is made anew. Windows keeps it in `versions.json` next to the projects.
- The content id, the app id and `masterVersion` do not change, so the console still knows the game and its saves.
- **Make .pkg** on the PS5 Builder page packs the program that is there. When an earlier version of the app built it, the package counts as made with that version, as `game.log` says too.

Both apps show the version at a finished game, such as "Made with XRecomp360 v0.6.1 (01.006.100)". The Mac app shows it on the Projects, Queue and PS5 Builder pages. A package from before the app kept a record has the number `01.000.000` and says "Made before XRecomp360 v0.6.0". When the app that runs is newer than the one that made the game, the line says that the game can be made again.

The rule is in `Models/GameVersion.swift` and `windows/app/engine/gameversion.py`. The tests of both apps read `Tests/game-versions.json`.

## Small updates

A `.pkg` made with v0.6.1 or later holds a start program that looks for a newer program before the game starts. **Make Update** builds that newer program from the same project.

| On the console, below `/data/xrecomp360/updates/<app id>/` | What it is |
|---|---|
| `info.bin` | Which game, `.pkg` and computer the update fits, with the sizes and checksums of the three files below. It is copied last, so half an update is never used |
| `update-<number>/update.prx` | The program of the game |
| `update-<number>/settings.txt` | All settings of the game. They replace the ones in the `.pkg` |
| `update-<number>/names.bin` | The names of functions, for `game.log` |

- The game files, add-ons, name and picture stay those of the `.pkg`. When one of them changed, or the `.pkg` is from before v0.6.1, the app says that a new `.pkg` is needed.
- When an update does not fit, is damaged or stopped before the game came up, the program in the `.pkg` starts and a message says why.
- Each program of a game gets a higher number. Each computer has its own mark for a game, so an update from the other computer is refused.
- **Send to PS5** uses FTP. It writes each file under a temporary name, renames it when all of it is there, and sends `info.bin` last. It works only in the folder of the one game. Of the older updates it removes all but the last one, and only files with the names above. The address is kept in the app's settings, a name and password are not kept, and none of them is written to a log.
- Every file and folder gets the permissions 777, because the PS5 does not load an `update.prx` without the permission to run (it answers `0x8002000d`). The app reads them back and says so when the FTP program did not set them.
- A connection that ends is opened again up to two times, and then the whole update is sent again. The console gets three minutes to store a file.
- The size that an FTP program shows for `update.prx` can differ from the file on the Mac, because NASPkg shows such files decrypted. That is no error.

The rules are in `Services/ReXGlue/PS5Update.swift`, `Services/PS5/UpdateSender.swift` and `xrecomp360-ps5-runtime/rexglue/app/update.h`.

## What stays on the Mac

The unpacked game is about as large as the package, and larger than everything else in a project. The package holds the same files, so the app removes them from `rexglue/ps5` when the package is made and has passed its check. The next package unpacks the game again, which took 17 to 47 seconds in the tests. **Make .pkg** on the PS5 Builder page does that by itself too.

| Part of a project | Measured size | After the package |
|---|---|---|
| Unpacked game, all discs | 7.3 to 14.5 GB | Removed |
| Folders of an earlier app id, and what an interrupted step left | Up to the size of the game | Removed |
| The `.pkg` | 7.2 GB in one project | Stays |
| Generated code | 270 to 460 MB | Stays until **Clean Up**. Without it the next build compiles the whole game: 7 to 26 minutes in the tests, against 2 when little changed |
| PS5 program | 126 to 189 MB | Stays until **Clean Up**, so that a new name, icon or setting needs no build |
| Settings, logs, history | Under 1 MB | Stay |

The compiled code and the program with its symbols, which a crash is looked up in, are in the Linux system and not in the project. The names of the last 100 builds stay there, so a crash of an earlier game can still be looked up.

The unpacked game stays when:

- the package failed, was cancelled, or was made before the files were unpacked again,
- the disc image or game folder is missing or was changed,
- a file in it was changed or added after the app unpacked it. The app says which one. Moving a project to another disk or Mac changes all files in this sense.

The app follows no links, and never removes a disc image, a package or a file it did not make.

**Clean Up…** in Settings goes further, for all projects in the list. It also removes the generated code and the PS5 program of every finished game, 400 to 650 MB for each in the tests. It shows the games and sizes and asks first. Afterwards a game can still be made again, repaired with a `game.log`, or given another name or icon, but its whole code is built again. The function hints, settings, history and logs are kept for that. A game whose `.pkg` was moved away, for example to a USB drive, is cleaned too, and the question says so.

A game keeps its code and program when:

- its last package failed or was cancelled, or none was made yet,
- the app worked on it again after the last package,
- the disc image or game folder is missing or was changed,
- a file in the code or the program was changed or added at a time when no step of the app ran. The app says which one,
- the project was imported from ReXGlue, because its code came with it.

## Several games

**Choose Games…** takes one or more games and puts them into a list. Nothing is made before **Start**. Then they move to the **Queue** page, also when there is only one, and the **Make .pkg** page is free for the next games. The first Start opens the Queue page.

- The list shows the name, files and discs of each game, and its switches, such as those for PS5 buttons, 30 pictures a second and the title on the icon. A game that has a project already comes with the name and switches of that project. The switches are saved in the project when the game's turn comes.
- When a disc is missing, the app asks for it as soon as the game is added. Start leaves out a game for which that question has no answer. A disc that was left out can still be added in the list.
- Before ReXGlue is set up, the app cannot read a game. The list says so, and a missing disc is then asked for after Start, before any code is made.
- Games can be added while the app works. The button is then called **Add to Queue**, and nothing is made from them before it is pressed. Their turn comes after the games that wait already. A game that is in the queue already is not added twice, and the app says so.

The Queue page shows the game that is being made with its steps, the ones that wait, and the ones that have ended. The number beside its name in the sidebar counts the games that are still to be made. The app makes one package after another, because all builds share one Linux system.

- A game that fails stays under Finished with the reason, and the next one starts. **Try Again** puts it at the end and needs no Start.
- **Cancel** stops the present game. The games that wait stay in the queue and go on after **Continue**. To change the switches of one, remove it and choose it again.
- **Repair from game.log…** is not part of the queue. The Queue page shows its steps and its result too.
- The next game becomes the active project, so it waits while a sheet about a project is open.
- The Mac does not go to sleep by itself while the queue works. Closing the lid of a laptop still does that.
- An update of the app waits until no game is being made. The queue is still there after it.
- The app reads the list of files in a disc image when the image is chosen, and again when its turn comes. An image whose end is missing or whose list is damaged is refused before any code is made. A program (`.xex`) inside that does not start like one gives a warning. The other files of a disc have no checksum anywhere, so wrong contents in them cannot be found.
- When the app crashed during a build, the Linux system stays on. The app stops it the next time it is opened, or after the next build. It leaves a system alone that it did not start.
- The queue is kept when the app quits or crashes, in `queue.json` next to the project list. The chosen games are there again, and the ones that had started wait for **Continue**, the one that was being made first. Nothing starts by itself. The list under Finished is not kept, the packages are.

`Models/PackageQueue.swift` holds the order, and `ViewModels/PackageQueueModel.swift` runs it.

## The game in the PS5 library

The name under the picture is the project's name, or the one on the **PS5 Builder** page. The picture is made each time a package is made:

- Games from about 2009 on carry a file `nxeart` with a picture of 420 by 320 pixels. It fills the tile.
- Other games have a picture of 64 by 64 pixels in the executable. It fills the tile too, and looks soft.
- If neither can be read, the tile holds the name alone.

The switch "Game title on the PS5 home screen icon" is off at first. With it, the name stands in the lower part of the large picture, and the small one is in the middle above the name, as in every package up to version 0.6.1 build 37. The project keeps the switch in `ps5/versions.json` and not in `settings.txt`, because the program on the console has no use for it. A small update cannot change the picture, so the switch is not on the Game Updates page.

An icon chosen on the **PS5 Builder** page is used as it is. The pictures come from the game file of the person who makes the package. They stay in that project, and none of them is in this repository or the app.

A file name such as `game.iso` or the number of a package says nothing, so the project then takes the title in the game itself. Reading that needs ReXGlue, so it works after the first setup.

## After a crash on the console

The program shows where it stopped as a message on the screen, with the first places on the stack and ReXGlue's last message if there is one. A photo of it is enough to start with. `game.log` holds the same and more:

- What the registers held, and the places on the stack with the names of the functions. The names lie next to the program in `names.bin`, which `rexglue/tools/place_names.py` makes with each build, so a log can be read without that build. A function of the game has its address as its name, such as `sub_82001000`. Not every place on the stack is a caller, because old values stay there. A value that is the start of a function is left out.
- "Calls up to here": the real callers, when the program ended itself with `abort` or an exception was not caught, and the kind of the exception.
- "Crashed in thread": which thread of the game it was, and the places in the game's code that called each other. After it comes what every other thread did, and before it the step of the graphics thread.

People post `game.log`, so this report copies nothing from the memory of the game or the console that can be a piece of a name, a path or a network address. Of a register or an address it says what it is: a number below 0x10000, `+1234567` for a place in the program, `stack`, `game f641xxxx` for the beginning of an address in the game's memory, or `other`. What looks like text or the address of a device at home is left out of the stack. The names that a game gives its threads and the words of an exception are left out too. `rexglue/tests/crash_report.cpp` lets a program crash with made-up names in all these places and looks for them in the report. The other lines of the log are not checked in this way.

A game can reach a function through a pointer only. The app finds most of these when it makes the package. ReXGlue notices a missed one when the game calls it, writes "Call to invalid or unregistered function" to `game.log`, and stops. **Repair from game.log…** reads these addresses, adds the functions and makes the package again.

It also looks for problems that a setting of ReXGlue helps with, and writes the setting to `settings.txt`:

| In the log | Setting |
|---|---|
| A crash at an address below 0x10000 | `runtime.protect_zero=false`, which lets the game touch the first 64 KB of memory as on the Xbox 360 |
| `has "invalid" type` | `gpu.xenos.allow_invalid_fetch_constants=true`, which accepts incomplete graphics commands |

## Settings and known problems

`settings.txt` in the `ps5` folder of the project has one `name=value` in each line: `hold_at_30=1`, or a setting of ReXGlue whose name begins with `gpu.` or `runtime.`. The app copies it into the package, and the program reads it at the start. A new setting needs a new package, not a new build. A program that was built before this was added knows only `hold_at_30`.

The triggers of a DualSense are set in the game, with L1 + R1 + touchpad. They are off at first, and `/data/xrecomp360/triggers` keeps the choice for each game. The app writes no setting for them. The program still reads the line `triggers=pedals.B.T.Z` or `triggers=gun.A.T.Z` that a test version wrote, with a digit from 0 to 8 for each strength, and the app leaves it as it is. Between such a line and the choice in the game, the last change counts. A missing line is no change. The strength of the rumble is set in the same box, from 0 to 8, and 4 is what the game asks for. It has a file of its own there, `<title ID>.rumble`, so an older program can still read the choice for the triggers.

`SDKData/known-problems.json` names games by their title id. Most of it are facts from the public compatibility reports of the emulator Xenia, so an entry is a lead and no proof. The app acts on an entry only when the setting does no harm to a game that does not need it. It never changes a value that is already in `settings.txt`. That a game's speed follows its pictures is only used to word the hint after a log.

Tested on a Mac with ReXGlue 0.15.0: Rainbow Six: Vegas stops at the start without `runtime.protect_zero=false`, and reaches its first mission with it. The other entries are not tested.

## Games with DLL files

Some games keep part of their code in DLL files. They are on the game's disc, so there is nothing to find or download. The app adds every DLL of the disc to the project, recompiles it, repairs its code like that of the main program, and links it into the PS5 program, because a PS5 app cannot open libraries that it brings along.

- If the main program needs a DLL that is not in the chosen files, the copy of the game is not complete. The app says so before the long build.
- ReXGlue puts a table for calls behind each program in the game's memory. When another DLL lies there, the app chooses a free place and writes it to the manifest as `function_table_base`.
- ReXGlue 0.15.0 does not load the DLL files that the main program names. `rexglue-0.16.1.patch` adds that, and the table of linked DLL files.
- When ReXGlue writes an address into a DLL's import table, it gives the page its old protection back. The PS5's memory code could not tell the old one, so up to version 0.4.4 the page became unreadable and the game crashed when the DLL started. Halo 3 did so on Linux and, with the PS5's answer copied, on a Mac. With the repair it reaches its main menu on the Mac. On a PS5 it now gets past that place with version 0.4.5, and stopped about 27 seconds after its start with another crash. That one is repaired too, and it plays on a PS5 with version 0.5.3. Rainbow Six: Vegas works on a PS5 with version 0.5.0.
- `rexglue/tests/run-dlls.sh` builds and runs a made-up game with five DLL files on Linux. At its end the game starts itself again, see the next section.
- Two DLL files can have the same name in different folders, as in The Orange Box. ReXGlue then names their code after the whole path. The game loads each one by its path.

## Several games on one disc

The Orange Box starts with a menu for five games. To play one, the program starts itself again and hands over which game to run. ReXGlue ended the program there. With `rexglue/rexglue-0.16.1.z-zzzz-new-launch.patch` it starts again in the same process and gets what it handed over. A game that wants to start another program of its disc still ends, because only `default.xex` is translated, and the log then names that program. On the Mac the menu and all five games start with the right picture. On a PS5 all of them start, and Quit goes back to the menu.

Before a program starts itself again, it can hand over the picture on the screen, so that the next start fades from it. ReXGlue ignored that picture and answered with an empty block of 64 bytes and a random size, so a red and white pattern filled the screen for a second or two after Quit. With `rexglue/rexglue-0.16.1.z-zzzzzz-last-picture.patch` the next start gets the picture that was handed over, and a first start is told that there is none. The Orange Box shows black for that time and not its loading picture, because the picture that it reads from memory is an older, black one: a game gets the pictures of the graphics processor back only after it has read there once. On a PS5 with version 0.5.8 the pattern is gone too. The Mac package for 0.16.1 does not have this repair, so a Mac program made by the app still shows the pattern.

Other games load a second program into the running one, such as Need for Speed: The Run with `nfs.splash.xex` and `nfs.main.xex`. The second program sets up the list of commands for the graphics thread again. ReXGlue then started at the beginning of the new list, but kept the end of the old one, so it carried out whatever stood in that memory and drew nothing more. Now the new list is empty until the program writes to it (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzzzzzz-second-program.patch`), and `game.log` says "The title sets up its ring buffer again". A unit test shows the fault with the same messages as the log of a player. With the repair the game gets past Start on a Mac, through its first scene and into the first drive, together with the repair for shader results below. It was not tried on a PS5 yet.

## Games on several discs

A game tells which disc a file is, and how many there are. When a disc is missing among the chosen files, the app asks for it. The game can also be made without it, and then says on the console which disc is missing. Discs of one game that are chosen together become one entry in the list.

- The package starts from the disc with the lowest number. That disc is in the folder `game`, and the others are next to it in `disc2` and so on. The order is in `ps5/discs.json` in the project.
- Each time a package is made, the app reads the other discs again. It stops when another game or disc lies in the place of one, and unpacks a disc again when its file is another one, also when that is older.
- When a disc is missing, the app asks for it before it makes any code, whichever button started the package. It goes on without the disc only when the person says so. Up to version 0.4.3 it only showed a note when the package was made from the active project, or when the disc could not be read yet.
- When the game asks for another disc, the program changes to its folder at once, without a question.
- The program is made from the first disc. The app warns when another disc has a program of its own with other code.
- Extra content that the game would copy from a disc to the hard disk, such as better textures, is used at its place on the disc. The game finds it installed and does not ask. A PS5 app has only 1 GB for copies.
- Plan free space for all discs together: about three times their size while the package is made. The unpacked discs are removed after that. The Mac's own disk needs 4 GB more for the Linux build system, also when the project is on another disk.
- `rexglue/tests/run-discs.sh` builds and runs a made-up game on two discs on Linux.

## Add-ons of a game (DLC)

A game can have add-ons, such as cars or levels. They are files of the Xbox 360's hard disk, and their folder has the name `00000002` in the folder of the game's title id. The list of chosen games has a line **Add-ons (DLC)** for each game. **Add…** takes several files at once, or a folder with all of them, also in folders inside it. The app only reads files that the person has. It finds and downloads none.

- The app reads from each file which game it belongs to, its name and its size, and leaves out a file of another game, one that is cut off, and one that is no add-on. It says which and why.
- The list is kept with the project in `ps5/addons.json`. Each time a package is made, the app reads the files again and stops when one is missing or is another one.
- The add-ons go into the `.pkg` in the folder `addons` next to `game`. They stay packed, so they need their own size and nothing is unpacked on the console. The app removes its copies after the package is made and never touches the originals.
- At the start the program registers each one at its place, as it does for extra content on a disc. The game finds it installed. The names of the files must stay as they are, because a game asks for an add-on by that name.
- A new package can have more or fewer add-ons. The program removes the entry of one that is no longer there. The saves stay.
- The licence in the file decides what the game may use of it. The app does not change it.
- An add-on that brings program code of its own cannot run that code, because only the programs of the disc are translated. The app warns about it. Updates of a game (title updates) are not add-ons and are not used.
- `rexglue/tests/run-addons.sh` builds and runs a made-up game with add-ons on Linux, and runs it again with one add-on less.

Tested with Splinter Cell: Blacklist:

- On a PS5 it changed from disc 2 to disc 1 and started the campaign. The mission itself was black, and the console refused the textures on disc 2 because their file is larger than 256 MB. Both are repaired, see the next chapters. With the repairs a PS5 changes the disc without a question and shows the mission, and the textures look right as far as the slow game let one tell. It was too slow to play there and could not save. The causes of both are repaired as well. With version 0.4.4 the game was played on a PS5 and ran smoothly, by eye and without a measurement.
- On a Mac the first mission shows, with the textures of disc 2.
- The change to disc 2 in the middle of the game was not reached.

## Questions and messages of a game

ReXGlue draws the windows that the Xbox 360 would show. `rexglue-0.16.1.patch` makes them large enough for a TV and lets the controller use them: the D-pad or left stick chooses, and ✕ confirms.

A window that asks for text, such as for the name of the character in The Elder Scrolls IV: Oblivion, has a keyboard on the screen, from `rexglue-0.16.1.z-…-text-entry.patch`. It is there in every game that calls `XamShowKeyboardUI`.

The keys and buttons are those of the Xbox 360's own keyboard, with the PS5's names. The drawing is our own.

| Button | What it does |
|---|---|
| D-pad or left stick, ✕ | Chooses a key and types it. A held direction goes on |
| □, △ | Backspace, space |
| L1, R1 | Move the cursor |
| L2, R2 | Symbols, accents, and back to the letters |
| L3 | Caps on and off |
| Options, ◯ | Done, Back |

What the game suggests is selected at first, so typing replaces it. The text never gets longer than the game's buffer allows. After Cancel the buffer stays as it was. `game.log` says how long a text the game asked for and how long the answer was, but never the text itself. A USB keyboard does nothing on the PS5, because the program does not read one. The PS5's own keyboard is not used: its functions are not documented and could only be tried on a console, while this one can be tested on a computer.

## Problems that were found in one game and concern others

| Problem | Can the app detect it? | What happens |
|---|---|---|
| Light and shadows are missing | Not needed. The cause was a mistake in ReXGlue 0.15.0, not in the game | Repaired in the PS5 runtime for every game |
| Lighting is wrong, such as a nearly white picture, because old data replaces what the graphics processor drew | Not needed. The cause was a mistake in ReXGlue 0.15.0 on systems with memory pages of 16 KB | Repaired in the PS5 runtime for every game |
| The picture is black while the game runs on, with sound and control | Not needed. The cause was a mistake in ReXGlue 0.15.0, not in the game | Repaired in the PS5 runtime for every game |
| Extra content of more than 256 MB on a disc is refused | Not needed. The cause was in the PS5 runtime | Repaired in the PS5 runtime for every game |
| The game reads back what the graphics processor drew | Yes, while the game runs | The PS5 runtime notices which parts of pictures a game reads, and gives it those |
| Things in the background and people disappear and come back | Not needed. The cause was in the fast reading back of shader results of ReXGlue 0.15.0 | Repaired in the PS5 runtime for every game |
| Whole things disappear at some camera angles and come back at others | Not needed. The cause was in how ReXGlue 0.15.0 reads the smaller sizes of a picture | Repaired in the PS5 runtime for every game |
| Lamps are white blobs with large flares, and lights shine through walls and people | Not needed. The cause was in how ReXGlue 0.15.0 counts what is visible | Repaired in the PS5 runtime for every game |
| The game is slow on a PS5, about 3 pictures a second, while the graphics processor waits | Not needed. The cause was in the reading back of pictures of version 0.4.0 | Repaired in the PS5 runtime for every game |
| "Saving" stays on the screen, and only the first save is kept | Not needed. The cause was in the PS5 runtime | Repaired in the PS5 runtime for every game |
| Stutter from new shaders, and from a screen with 59.94 instead of 60 refreshes a second | Not needed | Repaired in the PS5 runtime for every game |
| The game runs too fast | No, only a hint. A game that moves one step per picture asks the console for the same as a game that is made for 60 | **Hold at 30 pictures a second** on the Make .pkg page, off at first |

**Light and shadows.** Some games write depth from a pixel shader, for example to put back the depth of a picture that was drawn in strips. ReXGlue keeps 24-bit floating point depth of 0 to 1 as 0 to 0.5 on the graphics processor. Its Vulkan shaders did not halve the depth that a shader writes, so it was twice as large as the depth of everything else, and light and shadows drawn after it failed their depth test. Its Direct3D shaders do halve it. The change is in `rexglue-0.16.1.patch`, file `spirv_translator_rb.cpp`. A game that writes no such depth gets the same shaders as before.

**Old data over a new picture.** The Xbox 360 has memory pages of 4 KB, and the PS5 and Macs with Apple silicon have pages of 16 KB. When a game writes into a page, ReXGlue sends the whole page to the graphics processor again. A small picture that the graphics processor drew in the same page was then replaced by what the game's memory held there, which is old. Rainbow Six: Vegas measures its brightness in such a picture, and each measurement starts from the last one, so one such write turned the picture white for good. The runtime now remembers what the game's memory held in the 4 KB blocks next to other data, and leaves out blocks that the game did not change. If a game writes exactly the same bytes again into such a block, the picture stays.

**Black picture.** A game can ask the graphics processor to store a picture as whole numbers instead of fractions of 1. ReXGlue did not look at that choice, so a scene that was copied this way with a multiplier became white in every place, and the game read that as -1, which is black. Splinter Cell: Blacklist copies its lit scene like this. The runtime now takes the number of bits out of the multiplier. The change is in `rexglue-0.16.1.patch`, file `draw_state.cpp`.

**Shadow as a box.** The same kind of copy can ask for signed numbers of 16 bits, which end at 32767. Up to version 0.5.4 the limit was 65535, so 32768 was stored, and a game reads that as -32768. Forza Motorsport 3 draws the depth of the car into such a picture and marks the empty places with the highest value. They became the lowest one, so every place around the car counted as covered, and the road showed the whole square as a shadow. Signed numbers now stay between -32768 and 32767, also below zero (`rexglue-0.16.1.z-whole-numbers.patch`). On a Mac the box is gone, standing and in a drive. Splinter Cell: Blacklist, which copies its scene as signed numbers too, looks the same with and without the change. On a PS5 the shadow is right with version 0.5.5.

**Large content packages.** ReXGlue maps a whole package into memory. The PS5 runtime cannot map a file and loads it instead, up to 256 MB. The same patch reads packages and disc images at the place that is asked for, so their size does not matter.

**Saving.** Some games delete their old save before they write the new one. A save is a folder, and the C++ library deletes a folder with two system calls (`openat` and `unlinkat`) that the PS5 program does not have. So the first save worked and every later one failed, and the first one was kept. `rexglue/src/remove_folder_ps5.cpp` replaces that part of the library. In version 0.4.1 it still asked what is at each path first (`lstat`). Blacklist's saves were refused there too, and that call is the likely reason, so the replacement now only uses `unlink`, `rmdir` and the listing of a folder. Saving then seemed to work on a PS5. Loading such a save was not checked there. When a save or other content cannot be opened, deleted or created, the log names it with the step and the reason.

**Saves under a temporary name.** Mass Effect writes each save file under a temporary name and then renames it. The console's own function for that (`MoveFile`) names all drives as the folder of the new name, with the special number 0xFFFFFFFD. ReXGlue knew this number when a file is opened, but refused it in a rename. So the game threw the finished file away, and its saves held nothing, also those that seemed to work. Later it said that it could not save. With `rexglue/rexglue-0.16.1.z-zzzzzzzzzz-renamed-saves.patch` the rename works. On a Mac a saved game was there after a new start, but with version 0.5.9 build 22 on a PS5 the saves were still empty. The game asks for a rename that replaces no other file. Linux and the Mac have a system call for that. Elsewhere ReXGlue first asks what the file is with `lstat`, which the PS5 most likely refuses, and gave up there. With `rexglue/rexglue-0.16.1.z-zzzzzzzzzzz-moved-saves.patch` it goes on with `stat` and `rename`. The Linux test now refuses the same calls (`tests/retry_new_code.c`), and the test program for the PS5 renames a file in this way. If a rename is refused, `game.log` tells why ("The title may not rename"). With version 0.5.9 build 23 saving works on a PS5, also in the missions. Saves made before are empty and stay so: the game lists them, says that they cannot be accessed, and can save over them. The same patch lets `game.log` name each file that the drive needed 0.1 seconds or longer for ("The title waited"), at most 60 times.

**Black faces.** Gears of War draws the depth of the scene with two samples for each pixel, copies the first sample, and uses it as the depth of the picture to which it adds the light of each lamp. It moves the picture by a quarter of a pixel for this, so that the first sample of an Xbox 360 lies on the center of the pixel. The first sample of a PS5 or a Mac lies half a pixel higher. On surfaces that lean the wrong way the depth was then too near, and the light was left out: faces, armor and ceilings showed black areas with hard edges. ReXGlue now moves the picture so that its own first sample lies on the center (`rexglue-0.16.1.z-zzzz-first-sample.patch`). It does this for every game that moves its picture in this way, and changes nothing for the others. On a Mac the faces look like in a recording of an Xbox 360. With version 0.5.6 the game runs without problems on a PS5.

**Smooth play.** Three things cost pictures in games with many drawn objects, and all games profit from what changed (`rexglue/rexglue-0.16.1.z-late-results.patch`, `rexglue/app/shader_copies.h`). First, a game can let its shaders write to memory. ReXGlue waited for the graphics processor after nearly every such draw, up to 200 times per picture in Halo 3. Now results that the game was seen reading come together after one wait, and the others a few pictures later without a wait. Second, the commands for the graphics driver are written by a second thread. In version 0.5.2 this thread could change to another command list in the middle of a picture, when the graphics processor was done early. Passes were lost, and games ended by themselves. Now a list stays with its picture until it is sent. Third, ReXGlue's list of the shaders of a game is copied to `/data/xrecomp360/shaders`, because the PS5 removes the app's folder with the game. A game that is installed again makes its known shaders before it starts, instead of in the middle of playing. If three starts in a row end within 30 seconds, the list begins new. In game.log the line "Graphics thread" tells how often and how long the program waited for results, and what the second thread did.

**Late pictures.** A game for 30 pictures a second lets the graphics processor wait until a picture has lasted two refreshes of the screen, 33 ms. A picture that is only slightly late then waits for the third one, so a scene that needs 36 ms falls from 30 to 20 pictures a second at once. The logs of version 0.5.3 show such steps in the heavy scenes of Halo 3 and Splinter Cell: Blacklist. The screen of the PS5 shows finished pictures by itself, so a late picture does not need to wait. The game now gets its next refresh at once, and the real one is left out (`src/gpu/xenos/host/late_pictures.h` in the same patch). At most one refresh comes early and their number stays the same, so the game keeps its speed. In Halo 3 on a Mac, with pictures that were late, this wait fell from about 7 ms to less than 0.1 ms per picture. A game that waits on its own processor threads instead does not profit. `gpu.vulkan.late_pictures_at_once=false` in `settings.txt` turns it off.

Two smaller waits changed too. Games wait for each other's threads in short loops with a special pause, which ReXGlue left out. Such a loop took computing time from the other thread on the same core. The pause is back in the translated code, so a game has to be made again for it. And a game that asks what is visible, and does nothing until the answer comes, now gets it within about 0.1 ms after it is ready instead of 1 ms. Every 10 seconds `game.log` has a line "Waits" with the time spent on these waits and the number of late pictures that went on at once. Games run noticeably smoother on a PS5 with version 0.5.4, but the share of each change was not measured there. Pictures that need more than 33 ms of real work still come more slowly than 30 a second.

**Sound that hangs.** The console's sound library mixes with two or more threads, which meet at the end of every piece of sound. Each sets a mark and watches until all marks are cleared again. On an Xbox 360 each of these threads has a processor for itself. Here the system can pause one for a moment, and when the next piece begins within that moment, the thread misses the cleared marks and all of them wait forever. The sound stops, and a game that waits for a sound stops with it. The Orange Box did so in its menu on a busy Mac. With `rexglue/rexglue-0.16.1.z-zzzz-sound-threads.patch` a piece of sound begins only when the helper threads of the last one are back, for at most 250 ms. This holds for every game with this library. The same patch lets a game remove its sound output only after the running piece of sound has ended, for at most 1 second. The Orange Box does so when a game is chosen in its menu. Before, one more piece could begin while the threads were already ending, and the menu hung there.

**Network.** A game can open a network connection even when it is played alone. An Xbox 360 always allows that, also without a network. Forza Motorsport 3 sets up its network part before the first race and crashed there on a PS5. When the same call is refused on a Mac, the game crashes at the same place. With `rexglue/rexglue-0.16.1.z-offline-sockets.patch` a refused connection acts like one of a console without a network: what the game sends is lost and nothing arrives. The log then has the line "The host refuses to open a socket" with the error of the system. A PS5 with version 0.5.2 wrote that line with error 13, and the game went on into the race.

**Saves after deleting a game.** A game keeps its saves in the app's own folder (`/download0`), and the PS5 removes that folder together with the game. So the program also writes copies to two places that stay (`rexglue/app/save_copies.cpp`): the PS5's own saved data, which shows in its list of saved games under the game's name (`saved_data_place.cpp`), and `/data/xrecomp360/saves/<title id>/<app id>`. It does so about four seconds after a save changed, while the game goes on, and at the start for saves from an older version. When the app's folder has no saves at the start, as after a new installation, the newest copy is put back before the game runs.

- In each place two copies take turns, each with a checksum and read again after writing, so an interrupted or refused save never harms the last good copy. That is why the list has two entries for a game. When earlier copies cannot be read, they stay as they are, and new ones go to other entries.
- Each place works without the other. When the PS5 refuses its saved data or does not answer for 30 seconds, the game goes on with `/data` and a message says so. When neither works, the game runs as before.
- The PS5's saved data belongs to one app id. In `/data` the copies lie under the title id of the Xbox 360 game, so the same game finds its saves when it was made again in a new project with another app id. It then keeps copies of its own. Two different games never share a folder.
- Deleting the entries in the PS5's list does not start a game afresh: the saves in the app's folder and in `/data` are still there.
- Shaders and content from the discs are not copied. Together the saves can have 400 MB.
- The log has lines that start with "Saves:". The names and structures of the console's functions come from open source projects that run PS5 games, not from Sony's documentation. The converter in PS5_Vulkan shortens the library's name `libSceSaveData_native`, and then the addresses of the functions are 0, so `pack-app.sh` repairs that.
- **Seen on a jailbroken PS5 on system 13.60:** two small apps without a game found their save of 3 MB again after they were deleted and installed again, one from the PS5's saved data and one from `/data`. The first one also showed in the PS5's list. Real games kept their saves there too, when their packages from version 0.4.5 were deleted and installed again. The log of Halo 3 shows the copy put back from the PS5's saved data. The largest saves so far were 6 MB, from Forza Motorsport 3. They were written to both places and read again, but the logs do not show them put back. Larger ones were not tried. On Linux and on a Mac 263 checks passed with a pretended console, with calls that fail, end the program or never return (`rexglue/tests/save_copies.cpp`). `MAIN=saves_main.cpp APP_ID=PPSA99876 rexglue/build-on-mac.sh` builds a small app that does the same as a game with both places.

**Ending.** The PS5 refuses the normal end of a program (signal 12), which since the crash messages looked like a crash after everything was done. A game that ends itself now asks the system to close it. A small app without a game ended without a message that way on a PS5.

**Start.** The patch for whole numbers also repairs a crash that could happen when a game named a thread while the thread was starting.

On a Mac with Apple silicon some people in Splinter Cell: Blacklist are drawn stretched into long stripes. The translated shader is right: worked out by hand, it gives the right places. The same shader gives wrong ones on the graphics processor of the Mac outside the game too, and other wrong ones with other compiler settings. The PS5 uses another compiler.

**Things that disappear and come back.** A game can let a shader work out which things can be seen, and read the answer to decide what to draw. Splinter Cell: Blacklist does this five or six times per picture, for the scene and for its shadows, and always in the same memory. ReXGlue's fast way gave the game the answer that was ready, which was the one before: that of another view or of an older picture. For up to 442 of about 1000 things that was wrong. The runtime now collects the answers and gives them to the game just before the graphics processor reports that they are there, with one wait for all of them. `gpu.xenos.readback_memexport_fast=false` waits after every single draw instead.

**A game that stops while it loads, after a shader result.** A shader can write to all of a range of memory but often fills little of it, and the game keeps other data in the rest. The runtime gave the game the whole range back as the graphics processor had it, so what the game had changed meanwhile became old again. Need for Speed: The Run lost its list of free memory that way and stopped each time while the first drive loaded. The runtime now remembers what the game's memory held when the graphics processor got it, and gives back only the values that a shader changed (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzzzzzzz-changed-results.patch`). Ranges of more than 16 MB are still given back whole. Shown on a Mac with the PS5's settings, not on a PS5 yet.

**Less work for results and buttons.** Need for Speed: The Run fell to 26 or 27 pictures a second in its heavier parts on a PS5, because the graphics thread had too much to do. Three things took time without need (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzzzzzzzzz-less-work.patch`). The changed values of a shader result were compared one by one with a function call each. They are now looked at in groups, with the same outcome. To find out which results the game reads, the runtime went through all known results once for each read. It now goes through them once. And the search for button pictures looked at more than twenty small textures per picture that the game fills again each time. A texture that is loaded again in more than 60 pictures in a row is now searched only every 16th time, until a button is found in it. So a new button in such a texture can come about half a second late. On a PS5, with versions that changed every 20 seconds, a test version of this held 30 pictures a second in the two heaviest rounds. It searched only every 64th time. Reading the clock takes about 1 µs on a PS5, so many small time measurements slow a game down.

**Thin dark lines at the edges of triangles.** Infinite Undiscovery showed them on faces and clothes on a Mac. A shader adds a small rounding offset to the place in a texture, and the detail level was worked out from the sum, which was wrong at the edges on an Apple GPU. It is now worked out from the place before the offset (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzzzzzzzzzz-edge-gradients.patch`). Whether a PS5 ever showed the lines is not known. The version number of ReXGlue's shader translator stays the same. A higher one would throw away the list of effects that a game knows from earlier plays, and that list holds no translated shaders. So the first start after this takes longer once, because the known effects are made again before the game begins.

**Things that vanish for one picture in one half of the screen.** Many games draw a picture in two parts, left and right, and their lists of commands say in which part each command counts. Need for Speed: Most Wanted (2012) sets that choice once and then calls several lists, and those lists make choices of their own. The runtime used what the last list had left behind to decide about the next one, and so left some lists out of one half: houses and parts of the road were gone for one picture. The runtime now decides about each call by the choice of the list that makes the call (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzzzzzzzz-call-masks.patch`). On a PS5 with changing versions, 48 of 51 noticed gaps in 7758 pictures without the repair had this cause. With the repair 9 smaller ones were noticed in 7183 pictures, and none had this cause. With the repair alone nothing flashed any more on 30 December 2026. Eight other games were started with it on a Mac, and their pictures were right. A test of its own does not exist yet.

**Things that disappear at some camera angles.** To find out what is hidden, Splinter Cell: Blacklist makes a picture of the distances in the scene, and from it ever smaller ones, each half the size of the one before. A large thing is compared with a small picture. The shader that makes them gives its places in points of the size that it reads, but ReXGlue 0.15.0 always divided them by the full size. So from the third size on, each picture held only the enlarged top left corner of the one before, and large things were compared with that corner of the screen: they disappeared when something near covered it. The runtime now divides by the size that is read. In a mission on a Mac, all points of the third size were right after the repair (8192 of 8192, before it 1055), and a truck that disappeared at one angle stayed. On a PS5 nothing disappeared any more with version 0.4.3. Only the translation to SPIR-V is changed, which the PS5, Linux and the Mac use, and not the one for Direct3D.

**Lights that shine through things.** A game can ask the graphics processor how many points of a thing are visible, and then draws the flare of a lamp as bright as that. Splinter Cell: Blacklist asks about 25 times per picture and Batman: Arkham Asylum up to 290 times. A game may keep the count at the start of a question and the one at its end in two places. ReXGlue 0.15.0 took that for a mistake at the first question, never asked the graphics processor again, and answered "1000 points" for everything. The runtime now accepts two places and counts exactly. The graphics thread does not wait for an answer. It gives it to the game when it is there, and the game sees by its own mark that it still has to come. The counting happens within the drawing passes, because an extra pass for each question made Batman 30 % slower on a Mac. As it is now, neither game is slower there. If a graphics processor gives no answer, the game gets the 1000 points as before. On a PS5 the lights in Blacklist are right with version 0.4.4.

**New shaders.** The first time a game draws something, the driver makes the program for it, and the picture waits, at most 100 ms (`gpu.vulkan.async_wait_ms`). In Assassin's Creed II this took 56 ms on average on a PS5 and up to 223 ms, for 819 programs in 21 minutes, and nearly every long picture came from it. The runtime now makes a program without the driver's optimizations first, for the picture that waits. A quarter of the threads that make programs then makes the optimized one in the background, and it takes the place of the first. `gpu.vulkan.quick_pipelines=false` in `settings.txt` turns this off. 559 programs of the same game, made by the PS5's driver on a Linux machine: 44 to 46 ms on average with optimizations, 23 to 25 ms without. In the first 40 seconds of the game itself on that machine, 39 programs took 450 ms together instead of 886. On a PS5 the game was good with version 0.4.5, by eye. The gain was not measured there. The "Shaders" lines of `game.log` show it, with the number that was replaced as "improved later".

**Two halves.** Such a program has a vertex half and a pixel half, and up to version 0.5.4 both were made again for every combination and every other setting. Now they are made at the same time on two threads, each is kept, and the driver joins them in about 0.1 ms. A later program with the same half needs only the other one. The optimized program that follows is still made whole, so nothing changes for later pictures. Programs with a geometry shader or tessellation are made as before, because joining them takes as long as making them. In Halo 3, with the PS5's driver on a Linux machine, the first new programs took 41 to 47 ms on average instead of 65 to 71, and later single ones about 35 instead of 55. `gpu.vulkan.pipeline_halves=false` in `settings.txt` turns this off (`rexglue/rexglue-0.16.1.z-zz-pipeline-halves.patch`). The "Shaders" lines of `game.log` count the halves. The made-up program and Halo 3 run with them on Linux, and games made with version 0.5.5 played well on a PS5. The gain was not measured there.

**Shaders before their first use.** Before the driver can make a program, ReXGlue translates the game's shader, and the picture waits for that too. A game mostly loads its shaders into memory seconds before it draws with them. A thread in the background now looks through the parts of the game's memory that changed, recognizes shaders by their instructions, and translates them with the settings that the game's other shaders use. The translation itself is the same as before: 6,593 of 6,593 translations for 17 games were equal, byte for byte, and so were all 519 that were compared while four games ran. When a shader was not found, or needs other settings, it is translated at its first draw as before. A shader that lies in memory twice with the same instructions is made only once. On a Mac with an empty list of shaders, the time that the graphics thread translated after the first 5 seconds fell from 376 to 149 ms in Halo 3, from 430 to 144 ms in Call of Duty, from 58 to 22 ms in Need for Speed: Most Wanted and from 53 to 30 ms in Bayonetta. The driver's part of the pause stays. On a PS5 it is not measured yet. The "Shaders ahead" lines of `game.log` tell how many were ready, not found, too late or guessed wrong, and `gpu.vulkan.find_shaders_early=false` in `settings.txt` turns it off (`rexglue/rexglue-0.16.1.z-zzzzzzzzzz-early-shaders.patch`).

**A shorter start.** ReXGlue makes all known programs of a game before it starts, so that no picture waits for them. The driver made them anew at every start. Halo 3 has about 2,500 of them, and a PS5 with version 0.5.8 needed 38 seconds, with a black screen. What the driver made is now kept in `/data/xrecomp360/shaders`, in a file that ends with `.driver`, and the next start takes it from there. The list of programs stays complete, so nothing moves into the game. On a PS5 with version 0.5.9, Halo 3 needed 38.6 seconds at the first start and 3.3 at the next two, with a file of 17 MB. The first start of a game with this version, and the first with another driver, takes as long as before. When the list is long, a message on the screen says so. A damaged file is noticed and made again. The PS5 shows the game's start picture until the programs are ready, instead of black. `gpu.vulkan.driver_results_folder=off` in `settings.txt` turns the file off (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzz-kept-results.patch`).

What is new during play is added to the end of the file, at most once a minute. Version 0.5.9 build 22 wrote the whole file each time instead. In Skyrim that took 17 and 19 seconds for 10 MB, in a run in which the game had written more than 1 GB to the PS5's drive, and its own writes were slow then too. The whole file is only written again at a start, when it has more than 64 parts, is damaged, has the older form, or when much is missing in it. `game.log` says "Added" or "Kept" with the size and the time. On a PS5 with build 23, Halo 3 added 1 to 13 new results at a time in at most 0.08 seconds. On a Mac and with the PS5's driver on Linux, later starts read the parts, a file of build 22 and a damaged one.

**Simple shapes.** Games draw many rectangles, quads and points, about 340 per picture in Halo 3 on a PS5. The Xbox 360 makes them from few corners, and ReXGlue did that with a geometry shader, for which the PS5's driver needs extra steps on the graphics processor. The runtime now works out the corners in the vertex shader, as it always did on Macs, which have no geometry shaders. A test version of Halo 3 on a PS5 changed between both ways every 12 seconds. In the same scene with 1445 draws the graphics processor needed 9.5 ms per picture instead of 11.5, and no errors were seen in the pictures. The three settings `gpu.vulkan.force_expand_rectangle_lists_in_vs`, `gpu.vulkan.force_expand_point_sprites_in_vs` and `gpu.vulkan.force_convert_quad_lists_to_triangle_lists` with `=false` in `settings.txt` bring the old way back. The shapes need new programs, so a game that was played before makes some of its programs once more. The same test let the threads that make programs run behind those of the game, which gained nothing. `gpu.vulkan.pipeline_threads_behind=true` turns it on, and it is off.

**Rectangles from shaders with jumps.** To work out the corners of a rectangle, the vertex shader runs the game's shader three times, once for each corner. When the game's shader had a jump in it, ReXGlue 0.16.0 did not say where the second and third run start. All corners could then end up in a wrong place, and nothing was drawn. In Forza Horizon this hit two shaders. One makes the finished picture out of the drawn scene, so the race was black, with sound, map and speedometer. `rexglue/rexglue-0.16.1.z-zzzz-rectangle-jumps.patch` lets each run start at the beginning, for every game, with a test. On a Mac the race was black in the same way, and with the repair it can be seen and driven. Of 384 stored shaders, only these two changed. On a PS5 the race can be seen too.

**What limits the speed.** Every 10 seconds `game.log` says how long the graphics thread computed, how long it had no work, how long it waited for the graphics processor, and how many draws a picture has. When it computes nearly all the time, ReXGlue's graphics thread is the limit. When it waits for the graphics processor, that one is, and when it has no work for long, the game's own threads are.

**Less work for each draw.** In Red Dead Redemption on a PS5 (version 0.5.7) most scenes had 30 pictures a second, and those with more than about 4,000 draws had fewer: a draw cost the graphics thread about 6.5 microseconds. Three pieces of that work were done again without need, in every game:

- The search for button icons read the same small pictures again whenever a game loaded them again, about 15 per picture and 1.6 ms. Now it first makes a checksum of the bytes in memory and stops when it read the same bytes before (`rexglue/rexglue-0.16.1.z-zzzzzzz-known-pictures.patch`). New bytes at the same place are read as before.
- Each draw looked at the clock twice, for a number in `game.log` that only new shaders need. The logs of six games show the two steps with this look at 1 microsecond each on a PS5, much more of a draw than on a Mac, so the clock is probably slow there. That is not proved. Now only new shaders look (`rexglue/rexglue-0.16.1.z-zzzzzzz-less-per-draw.patch`), and `game.log` says at the start what a look costs: "A look at the clock takes … ns".
- The settings of a texture's filter were worked out again for each draw. The last ones of each place are kept now, in the same patch. In Red Dead Redemption that spares 84 of 100.

On a Mac, the title scene of Red Dead Redemption with about 3,960 draws needs about 7 % less time of the graphics thread. The button icons are found as before in Gears of War, Bayonetta and Forza Horizon. On a PS5 with version 0.5.8 Red Dead Redemption has 28 to 30 pictures a second.

**Draws with the same settings.** The last level played of Call of Duty: Modern Warfare 2 had 35 to 41 pictures a second on a PS5 (version 0.5.8, build 20), with 8,000 to 8,800 draws in each, and the graphics thread computed nearly all the time. Of these draws, 95 of 100 change no setting. `rexglue/rexglue-0.16.1.z-zzzzzzzzz-same-settings.patch` leaves out what comes out the same, in every game:

- The program notices whether a setting, a shader constant or a texture's description really gets another value. If not, the values from the draw before stay: the render targets, the view, the dynamic states and the constants.
- The address of a draw's index list stood among the constants, so all of them were copied for each draw. Ordinary vertex shaders do not read it, and it is now only written for those that do.
- The second thread that writes the commands for the driver now also hands them over, except at the end of a picture and when the game waits for a result.
- Short times are taken from the processor's counter. One look at the clock takes 908 ns on a PS5.

On a Mac, a scene of the first level with 7,270 draws needs 7.4 and 8.1 ms of the graphics thread per picture instead of 9.8 to 12.3, with the same picture. Part of that belongs to the Mac's driver, so a PS5 gains less. On a PS5 with version 0.5.8 the busy level has 54 to 59 pictures a second.

**More work for the second thread.** In busy scenes the graphics thread computes nearly all the time on a PS5, while the thread that writes the commands for the driver computes about a sixth of it. `rexglue/rexglue-0.16.1.z-zzzzzzzzzz-recorder-writes.patch` gives it two more pieces of work. The PS5 program switches both on, and both need `gpu.vulkan.recording_thread`. A line such as `gpu.vulkan.recorder_writes_descriptors=false` in the package's `settings.txt` switches one off without a new build:

- `gpu.vulkan.recorder_writes_descriptors`: the descriptor sets of draws are written together with the commands that use them. When the graphics thread writes commands itself, it first waits for the second thread, as these commands may use sets that the thread still has to write.
- `gpu.vulkan.recorder_begins_commands`: the second thread resets and begins the command buffers that it writes.

On a Mac, the scene of Call of Duty: Modern Warfare 2 with 7,200 draws needs 4.8 ms of the graphics thread per picture instead of 5.1 with the KosmicKrisp driver (four runs each), and 5.5 instead of 6.9 with MoltenVK (three runs each, 4.9 to 6.7 and 6.3 to 7.8). The pictures per second stay the same there, as the thread is not the limit. In a race of Need for Speed: Most Wanted with 1,430 draws, two runs show no difference (2.1 microseconds per draw with and without). The Vulkan checker reports nothing that it does not report without the settings. With both on, Halo 3, Need for Speed, Red Dead Redemption, Forza Horizon, Portal 2, Bayonetta, Resident Evil 5 and The Orange Box ran on a Mac without a crash, the last two only in their menus. Not run on a PS5 yet.

**What the threads do.** The program looks at every thread about 100 times a second, at uneven intervals, and writes what it saw every 10 seconds (`rexglue-0.16.1.z-zzzzz-log.patch` and `rexglue/app/what_runs.h`). A thread only marks when it starts and ends a wait, so the game does not wait for the log. The shares are samples, so small ones are rough. The lines are:

- "Graphics steps": what the graphics thread was busy with or waited for, such as textures, pipelines, memory, or the lock of the memory.
- "Speed": pictures a second now, and the most in this run. Some games move on by one step for each picture. Such a game plays in slow motion when it makes fewer pictures, and this line says how slow it would be.
- "Game thread": the thread that finishes the pictures and up to five others that work the most. The line has the start address of the thread, the name that the game gave it, how much of the time it worked and what it waited for. After that come the places in the game's code where it was seen most often, each with the places that called it. The addresses are those of the recompiled code, so `sub_82001000` in the generated project starts at 82001000. "Computed" is the processor time, written at waits. When it is much lower than the share of "works", the thread wanted to go on and could not.
- "Missing in … pictures", only when something was left out: draws whose shader was not ready, or that failed and at which step, parts of a picture that were not copied, and textures that could not be made or loaded, with the size, format and address of the last one.
- "Visible", only for a game that asks: how many visibility tests a picture has and how many of them saw no pixel, how often the game asked where on the screen something is, and how many draws it left out of a part of the picture. A game leaves out objects for these answers, so objects that vanish can come from here.
- "PS5 buttons", every 30 seconds when something new was seen: how many pictures the search looked at, which one was most like a button and was not taken, and which sizes and formats it did not look at.

The second line of `game.log` is the name of the game as the app shows it, with its title ID, and a crash report repeats it. The name in the first line is the short one of the ReXGlue project, which two games can share. A name that came from a folder is not written, because it can say something about its owner: the title in the game takes its place, or only the title ID stays. The third line is the version of the app that made the program.

The last four earlier runs are `game1.log`, the newest of them, to `game4.log` (`rexglue/app/log_files.h`). Up to version 0.6.0 they were `game.log.1` to `game.log.4`, which GitHub does not take. At its first start a newer program gives them the new names. When there are logs with new names already, old ones stay as they are.

**What holds the graphics thread up.** Two more lines come every 10 seconds (`rexglue/app/graphics_lines.h`):

- "Graphics thread's place": its priority, how long it neither computed nor waited for anything that the program counts, how often another thread pushed it aside, how often it gave its core back by itself, and on which cores it was. Much unknown time and a high number after "pushed aside" mean that other threads take its core. Much unknown time and a high number after "gave its core back" mean that it waits for something without a count, such as a lock. The two numbers are left out when the console does not give them.
- "Textures": how many textures and how much of the game's memory were loaded per picture, how many drawing passes a picture has, how often the game wrote next to a texture and how often that texture was still the same, how often textures were told to look at a page that is not watched, how often one was spared when the graphics processor wrote next to it, and what the search for buttons cost.

**Pauses.** `game.log` has a line for each gap of 0.2 seconds or more between two pictures, at most four in 10 seconds: "Pause: 606 ms until 551.20, the game sent nothing for …". It also says how long the picture waited for new shaders and for the graphics processor, and how much the game loaded and stored in that time. At its end it says what the graphics thread did itself: how long it computed, copied the game's memory, loaded textures and looked for buttons (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzz-pause-lines.patch`). On a Mac, Halo 3 pauses for 0.5 to 2 seconds while it loads a level, with hundreds of megabytes loaded. It pauses for 0.3 to 0.6 seconds when it goes back to the last checkpoint, with about 10 MB loaded. Two causes in ReXGlue are repaired in `rexglue/rexglue-0.16.1.z-zzz-shorter-pauses.patch`:

- The checksum that games make over their data was calculated byte by byte. Halo 3 makes one over 8 MB when it goes back to a checkpoint, and the picture waits. On a Mac this took 33 ms and takes about 10 ms now.
- ReXGlue brings a compiler for a few shaders of its own. It started when a game first drew a finely divided surface, and that picture waited 55 ms for it on a Mac. Now it starts before the game.

Neither was measured on a PS5 yet.

**Short sleeps.** A thread can offer its place to other threads with a delay of 0. On an Xbox 360 it goes on at once when no other thread needs the place. ReXGlue put a thread below the normal priority to sleep for 0.1 ms each time. Splinter Cell: Blacklist does this once per object, about 150 times per picture, and the picture waits for that thread: on a Mac this cost about 20 ms per picture. Now such a thread sleeps every 16th time only (`rexglue/rexglue-0.16.1.z-zzzz-short-sleeps.patch`), which costs about 2 ms. `game.log` says every 10 seconds how often a game does this and how long it slept: "Short sleeps: …". With version 0.5.6 on a PS5, the game showed a steady 30 pictures a second nearly all the time, and slept for 0.08 seconds in 10.

**Memory that the game writes.** The graphics processor works with a copy of the game's memory. ReXGlue protects each part that it copied, so that the next write of the game causes a fault, and copies the part again before its next use. Need for Speed: Most Wanted writes to about 500 places per picture in a race. There the thread that draws had no pause left on a PS5, for 17 to 33 pictures a second. Three things made it worse, all repaired in `rexglue/rexglue-0.16.1.z-zzzz-written-memory.patch`:

- A write also counted for everything around it, within 64 pages. A PS5 has pages of 16 KB in place of the 4 KB for which this was made, so that was up to 1 MB, and 70 % of the copies held nothing new. Now it counts for pages near it that the game often writes, and for the pages that follow when a game fills a buffer.
- After every picture all of the memory was copied again when used, in case a write was not noticed. Now a 128th part of it is, another one each time. In the tests every write was noticed.
- Every page was protected and copied on its own. Neighbours that the game has written too are now handled together.

On a Mac this makes about 300 protections in place of 800 and about 370 copied pages in place of 1,400 per picture of the race. In one place of the race and without the drawing itself, 100 pictures took 1.9 seconds in place of 4.2. `game.log` says every 10 seconds what a game needs: "Memory: …".

On a PS5 this was not enough. In the logs of six games, a copy cost about 0.03 milliseconds plus 0.01 for each page, however little of the page was new. Need for Speed: Most Wanted spent about half of the drawing thread's time on it, for 17 to 29 pictures a second. The likely reason is the protection itself: each one is a call to the system, and the game's threads hold the same lock while their writes are handled. So a page that the game writes all the time is no longer protected (`rexglue/rexglue-0.16.1.z-zzzzz-open-memory.patch`). A game must have written its data before it sends the commands that use it. After each new batch of commands such a page is compared with what was copied last, and only the parts that changed are copied, in steps of 1 KB. A page that stays the same for a while is protected again, and so is one that a texture fills. The setting `exact_write_invalidation` turns this off.

On a Mac, a race then needs about 35 faults per picture in place of 130. A game that changes data after it sent the commands gets the change with its next batch. Of the games tried, Forza Motorsport 3, Forza Horizon and, rarely, Red Dead Redemption did this, and no difference was seen in the picture. `game.log` says every 10 seconds what this costs: "Open memory: …" for the comparing, and "Protected memory: …" for the protecting, the waiting and the faults of the game's threads.

On a PS5 with version 0.5.7 races are much smoother, with slight drops left. The log gave the real cost: about 0.03 to 0.04 milliseconds for each protection and 0.05 for each fault. The first race had about 16 to 23 faults per picture and a later one 76 to 114. Open pages had 1,024 places in memory and kept them after the game stopped using them. On a Mac, 980 were taken after a single race, so the likely cause is that a later race found none free. Now there are 1,536 places, and when they run short, the pages that were not needed the longest, for at least 32 pictures, give theirs back (`rexglue/rexglue-0.16.1.z-zzzzzz-reused-places.patch`). In a test on a Mac with only 500 places, a race had about 70 to 100 faults per picture without this and 35 to 70 with it. Together with the open pages at the ends of textures (below), a race on a Mac has about 4 to 7 faults per picture in place of 20 to 40. "Open memory: …" also says how many places are taken. On a PS5 with version 0.5.8 Need for Speed: Most Wanted has 48 to 60 pictures a second.

**Textures next to other data.** ReXGlue notices writes per page of memory, and a page of a PS5 or a Mac holds 16 KB, four times that of the Xbox 360. A texture often begins or ends in the middle of such a page. Bayonetta writes to the memory right next to many of its textures in every picture, and each time ReXGlue took the whole texture for changed and loaded it again, and the search for button icons read it again too. In one scene that was 86 of about 180 notices per picture. `rexglue/rexglue-0.16.1.z-zzzzz-shared-pages.patch` keeps a checksum of the parts of a texture that lie in such pages, and loads the texture again only when its own bytes changed. A write to a page that belongs to the texture alone counts as before, and so does everything that the graphics processor draws. This holds for every game, with tests. On a Mac the graphics thread needs 10.2 to 10.6 ms per picture for 640 to 796 draws of that scene, and needed 14.9 ms for 563 to 602 before. The "Memory" lines of `game.log` now count all loaded textures, up to version 0.5.6 they left most of them out. On a PS5 with version 0.5.7 the game runs better, but is still slow in some levels.

**Open pages at the ends of textures.** That was not enough for Bayonetta. In a later level on a PS5 the game still wrote about 300 times per picture to pages that a texture only shares. The textures were spared, but each write still cost a fault, a copy and a new protection: 5 of 10 seconds of one thread of the game, and 3 of the graphics thread, for 29 to 37 pictures a second. Such a page is now left open too (`rexglue/rexglue-0.16.1.z-zzzzzzz-edge-pages.patch`). After each new batch of commands the textures at its ends compare their own part when they are used. A page that a texture fills is still protected.

Three more loads of textures without need are gone with it. When the graphics processor draws something into a page, only the textures that it wrote to are loaded again, counted in the 4 KB of a page of the console. A write next to a texture no longer counts for the pages that the texture fills. A texture that is loaded again no longer closes the open pages at its ends. On a Mac, in the scene with the moon, this makes about 2 faults per picture in place of 87, 0.1 ms of copying in place of 0.5, and 168 drawing passes in place of 214. A test version compared textures in use with the game's memory at random, and found none that was out of date. On a PS5 with version 0.5.8 Bayonetta has 60 pictures a second.

**The place of the graphics thread.** On a PS5 every thread has the same priority. In Resident Evil 5 ReXGlue's graphics thread never got more than 5.1 of 10 seconds of processor time there, no matter how much there was to draw, and nearly never waited for work. In five other games it got 7 to 9 seconds. The likely reason is a busy thread of the game on the same core, which takes half of the time. `rexglue/rexglue-0.16.1.z-zzzzz-threads-first.patch` puts the graphics thread and its helper, which writes the driver's commands, 10 places before the game's threads. Both sleep when they wait, so they do not keep the game from its work. `game.log` says at the start whether the console agreed: "The graphics thread goes before the title's threads: priority 700 to 690, answer 0". `gpu.vulkan.graphics_threads_first=false` in `settings.txt` turns it off. This works on a PS5 only. There Resident Evil 5 then ran at 30 pictures a second nearly all the time, also in heavy scenes.

**Calls to a waiting thread.** When a game reads a file in the background, the console calls a function of the game at the end. Resident Evil 5 does this up to 1.18 million times in 5 seconds while it loads. For each one ReXGlue took a new page of memory, protected it and gave it back. `rexglue/rexglue-0.16.1.z-zzzzz-user-callbacks.patch` takes the small blocks from the pool that ReXGlue has for such things. On a Mac the changes to the protection of memory went from about 500,000 to under 2,000 in 5 seconds of loading. This makes loading easier, and is not the reason for the slow play. The gain was not measured on a PS5.

**The end of a sound.** Need for Speed: Most Wanted stopped when the first race started. The game decodes its sounds with the Xbox 360's sound decoder (XMA) and waits in a loop until it has all samples of the data that it passed. ReXGlue 0.15.0 and 0.16.0 kept two things from it, both repaired in `rexglue/rexglue-0.16.1.z-zzzz-sound-end.patch`:

- ReXGlue holds the last 320 samples of a frame back until the next frame comes, so the end of each sound was missing. It is now completed with a silent frame, but only when the game asks for the output 1,000 times or after half a second. Other games, such as Splinter Cell: Blacklist and Halo 3, pass their sounds in small pieces and run out of data in between, and there the held samples have to wait for the next piece.
- When the rest of a frame was in a buffer that the game had not passed yet, the decoder noted that and never removed the note. From then on it decoded one frame per request in place of all, and the game waited for the others.

On a Mac the game stopped at the same place as on the PS5, and its sound thread already hung in the menu. With the repair the races can be driven, on a PS5 too.

**Data that is no sound.** Forza Horizon ended in the middle of a race on a PS5 with a test version. The system stopped the program inside a copy that ReXGlue's sound decoder makes of each frame. A frame begins with its length, and ReXGlue used any length as it was. With a length of less than the rest of the byte that the frame begins in, the copy got a size far beyond all memory. `rexglue/rexglue-0.16.1.z-zzzz-sound-frames.patch` repairs the copy for few bits and skips a frame that is no longer than its header or longer than two packets, up to the next packet, with tests. `game.log` then says "Skipped data that is no frame" with all that is known about the place, for the first 20 of them. On a Mac no such length came in 200,000 frames of a race, so where it comes from on a PS5 is not known, and that a length was the reason is concluded from the place of the crash. With such lengths put in on purpose, one in 4,000 frames, the race and Halo 3 went on. On a PS5 with version 0.5.7 a race was driven to its end.

**The hard disk cache.** A game can copy its files from the disc to the hard disk of an Xbox 360. ReXGlue keeps this cache in memory. Skyrim filled it with almost 5 GB within a minute, and on a PS5 the graphics share that memory. With `rexglue/rexglue-0.16.1.z-zzzzzzzz-cache-file.patch` the first 256 MB stay in memory and the rest goes to a file in `/data/xrecomp360`. The file loses its name as soon as it is open, so the system removes it when the game ends, also after a crash. When the file cannot be written, or less than 2 GB are free on the drive, the cache goes on in memory as before. On a Mac Skyrim then took 2.6 GB in place of 6.9 GB. On a PS5 with version 0.5.8 Skyrim holds about 30 pictures a second. In game.log the lines "Memory taken" and "Memory of the game's pictures" tell every 30 seconds what the program, the graphics, the textures and this cache hold. With version 0.5.9 build 22 on a PS5, `game.log` showed Skyrim waiting for this file again and again, up to 0.6 seconds for 128 KB. The game copies its disc as fast as it can, and the drive of the PS5 seems to take only about 1 MB a second after the first gigabyte. Writing from a thread of its own did not help, because the copy filled every queue at once. So for Skyrim the hard disk now says that it is full after 256 MB (`cache_full_at_limit`, set in `app/game_main.cpp`, with `rexglue/rexglue-0.16.1.z-zzzzzzzzzzz-full-cache.patch`). The game then reads the rest from the disc. On a Mac with a drive slowed down to 4 MB a second, the game started sooner and waited for no write. On a PS5 with version 0.5.9 build 23 Skyrim held 256 MB and wrote no such file. It ran for five minutes at about 30 pictures a second, with no pause over 0.3 seconds. Other games keep the file, because each game can take a full hard disk in its own way.

**Memory for threads.** Red Dead Redemption showed a black picture on a PS5 with a test version. An Xbox 360 game has 480 MB, and ReXGlue refuses everything beyond that, as the console does. This game asks once how much is free, takes all but 91 MB of it for itself, and needs nearly all of the rest for its threads, sounds and pictures. ReXGlue counted the memory of a thread's stack in steps of 64 KB, the Xbox 360 in steps of 4 KB. That is up to 60 KB too much for each thread and 1.4 MB for the about 30 threads of this game. The last threads could not start, and the game tried again four times a second. `rexglue/rexglue-0.16.1.z-zzzz-thread-stacks.patch` counts what the console counts, with tests. On a Mac the game now gets to its first scenes with about 0.3 MB left. On a PS5 with version 0.5.7 the game can be played.

**Marks for visibility tests.** A game can ask the graphics processor how much of an object is visible. Red Dead Redemption uses the memory of an earlier test again without waiting for its result: it writes a mark to both halves of that memory in two commands and lets the graphics processor wait until it reads them. ReXGlue gives results late, so that the picture does not wait for them, and an earlier result between the two commands replaced the first mark. The graphics processor then waited for good and the picture stood still. On a Mac this happened in 2 of 6 starts. `rexglue/rexglue-0.16.1.z-zzzz-visibility-marks.patch` gives up a late result when the game has written over its memory since, because on the console it would have come before. This happens more than 200 times in the first two minutes of the game, and 8 starts with the change did not stop. On a PS5 the game no longer stopped there.

**Visibility tests in two parts of a picture.** The memory in which an Xbox 360 draws holds no whole picture of 1280 × 720 with smoothed edges. Many games draw the upper part first and then the same objects again for the lower part. A visibility test then counts in both parts, but the console's graphics library marks only the last end as an end. ReXGlue took the end in the upper part for a new beginning and wrote 0 there, so an object that was only in the upper part counted as hidden. In one picture of Red Dead Redemption near the Armadillo station this hit 14 of 24 tested objects, and the game left them out: people and things disappeared and came back when the view moved. `rexglue/rexglue-0.16.1.z-zzzzzz-counts-in-parts.patch` writes what was counted so far at every such place and goes on counting, as the console does. Red Dead Redemption is playable on a PS5 with version 0.5.7. The effect of this change alone was not checked there.

**Draws in one part of a picture only.** So that not everything is drawn twice, the console measures where each object is on the screen, and the game leaves it out of a part that it does not touch. ReXGlue always answered with the full screen. `rexglue/rexglue-0.16.1.z-zzzzzz-measured-places.patch` lets the vertex shaders of such games note the smallest and largest position of each draw. Before the game reads the answers, the graphics thread waits for them, 6 milliseconds at most (`gpu.vulkan.screen_extents_wait_ms`, 0 turns it off). Whatever is not known for sure, such as an object that reaches behind the viewer, still counts as the full screen. After a wait that was too long, the next 60 pictures do without. In the first scene of Red Dead Redemption a picture has about 3,840 draws in place of 6,050 on a Mac, and looks the same. The line "Visible" in `game.log` says how many answers were measured, how many draws the game left out and how long the thread waited. Red Dead Redemption is playable on a PS5 with version 0.5.7. The effect of this change alone was not checked there.

**Reading pictures back.** On the Xbox 360 the program and the graphics processor share one memory, so a game can read what was drawn, for example to set its brightness. ReXGlue leaves such reads without the picture unless `gpu.xenos.readback_resolve` is on, and then it copies every picture. The value `auto` is added in `rexglue-0.16.1.patch`, and the PS5 program uses it for every game:

- It takes the access to the first four copies of each part of a picture, and to one in 60 frames after that. An access by the game then causes a fault, which names the place, and the access is given back.
- A part that was read is copied to the game from then on. `game.log` says "The title reads the picture part at …".
- Only the first access to a page of 16 KB is seen. When a game has other data next to a picture in one page, a part of up to 64 KB is given back whole, and of a larger one only that page, until the game reads elsewhere in it.
- A part that is drawn for the first time, or again after 60 frames without it, is always copied to the game (`rexglue-0.16.1.z-one-time-pictures.patch`). A game can draw something once and read it once, and the watch would see that too late. Forza Motorsport 3 does this while a race loads: it draws 32 x 512 strips of blurred asphalt, reads them and compresses them for the road at speed. Up to version 0.5.3 it got old memory for them, and from about 40 mph the road showed black and white tiles, which looked like flicker. On a Mac the road is clean with the change, and almost all of these copies are made while the game loads.
- In version 0.4.0 the access was taken again from every waiting page after each copy of a picture, one system call per page, also when it was taken already. In Splinter Cell: Blacklist these were about 350,000 calls a second on a Mac, which it hardly noticed. Now a page that is closed already is left alone, and pages next to each other are closed with one call: mostly 250 to 1,600 calls a second in the same game.
- `gpu.xenos.readback_resolve=none`, `fast` or `full` in `settings.txt` replaces it.

**A better picture.** The page Picture of the box in the game (L1 + R1 + touchpad, then R1) changes three things while the game runs. `/data/xrecomp360/triggers/<title ID>.picture` keeps the choice for each game. Up to version 0.6.0 two of them were switches on the Make .pkg page, which wrote to `settings.txt`. The app does not write these lines any more and leaves those it finds. The program starts from `present_sharp` until something is chosen in the game. With no choice, smoother edges are FXAA, and the rest is off.

- "Frame generation" shows a made picture between two of the game (`rexglue/effects`). Crux2 looks for motion in both pictures with a search of its own, FSR 3 optical flow uses AMD's search with the picture made by Crux2, MihawkGen a small neural network, and Mihawk blend only mixes both pictures. Each game picture is held back by about half the time between two of them. A kind is made ready when it is first chosen, which can stop the picture for a moment. In tests of build 39 of version 0.6.1 on a PS5, Crux2, FSR 3 optical flow and MihawkGen all tore edges, and only the blend did not. So the blend comes first after Off. It moves nothing, and shows fast things twice and softer instead. The other three needed about 2 to 2.5 ms of the graphics processor for each picture on average, the blend 0.1 to 0.5 ms.
- "Smoother edges" is FXAA or SMAA, never both. SMAA took 0.1 ms in the same test.
- "Sharper picture" does what `gpu.xenos.present_sharp=true` and `gpu.anisotropic_override=5` do. Most games draw 1280x720 or less, and the picture is enlarged for the screen. The first line enlarges it along the edges it finds, with the first step (EASU) of AMD's FidelityFX Super Resolution 1.0, in place of blending neighbours (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzz-sharp-enlarging.patch`). On one picture, 94 % of the colour values were the same as with AMD's own shader and 99.4 % differed by at most 1 of 255. A Mac's graphics chip needs 0.4 ms for it at 1920x1080. The second line filters textures up to 16 times in place of 4, which shows on roads and floors seen at a flat angle.
- FXAA is what `gpu.xenos.swap_post_effect=fxaa` does, the edge smoothing FXAA 3.11 by NVIDIA. ReXGlue had it only for Direct3D 12 and a simpler one for Vulkan, which took pixels out of small text on the PS5 in a test version. Now both use the same, and lines of up to three pixels, such as the strokes of letters, stay as they are (`rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzzzz-kept-letters.patch`). Very thin things such as wires and grass are not smoothed for the same reason. A Mac's graphics chip needs about 0.1 ms for a picture of 1280x720.

A program built before version 0.6.0 does not know `present_sharp` and has to be built again. With a test version on a PS5, Halo 3 with either switch or both and Forza Horizon with both ran as fast as before, mostly 30 pictures a second. A higher drawing resolution (`gpu.resolution_scale_x=2` and `gpu.resolution_scale_y=2`) can be tried by hand. It takes about four times the memory and work for the picture, so expect trouble in most games.

**Too fast.** The switch writes `settings.txt` next to the program, and the program then gives each picture at least two refreshes of the screen. **Repair from game.log…** points to the switch when the log has at least three parts of 10 seconds at an even 30 pictures a second and three above 36. That fits a game which holds 30 in its menus and was slowed down by the Xbox 360 in play. It also fits a game with films at 30 and play at 60, so the app never turns the switch on by itself.

## What it cannot do

- See how a game plays. Wrong graphics, wrong speed, stutter and most crashes need a person who looks, and a fix written for that game. Such a fix can then go into a profile, and is automatic from then on.
- Games with more than one full program, such as a second one for multiplayer. The package holds `default.xex` and its DLL files, and the app warns.
- Instructions that ReXGlue cannot translate. It warns.

## A fix in a profile

`hooks` in a profile names a `.cpp` file next to it, the functions it hooks, and the ReXGlue versions it was tested with. The app adds the file to `src/<project>_hooks.cpp`. Only files that come with the app are used, never code from a profile that somebody sent. A file holds addresses and code of our own, and nothing from the game.

### PS5 button icons

Two games have icons made for them by hand, see below. For every other game the program looks for them by itself while the game runs (`rexglue-0.16.1.patch` and `rexglue-0.16.1.z-button-icons.patch`):

- It looks at every small picture (16 to 128 pixels wide) that the game hands to the graphics chip, and compares round ones with the letters A, B, X and Y. It holds the letters as lines, not as pictures from a game.
- It changes nothing until it has seen all four letters in pictures of the same size and kind. Two are enough when both have their usual colour (green A, red B, blue X, yellow Y) and prove each other: Y with another one, or A with X. Then it draws a cross, circle, square and triangle in their place, in the game's memory. The game's files stay as they are.
- A button can also lie on a ground of one grey instead of a clear one, with a soft glow around it. The ground stays, the glow goes. A see-through button is recognised as well.
- Forza Motorsport 3 has grey buttons, and mostly shows only A and B, which could be other signs as well. So the program knows these two, in their two styles, by a checksum of 8 bytes each, and nothing else from the game.
- The buttons can lie in one large picture with other signs, up to 2048x2048 points (`rexglue-0.16.1.z-zzzzz-large-button-sheets.patch`). Bayonetta has such a one. Up to version 0.5.6 the limit was half of that. A picture that the graphics processor draws itself is not searched. Bayonetta's sign for START keeps its look.
- Letters can be bright or dark. Around a dark one the program leaves out the button's shadow and its dark rim.
- Gears of War has two more pictures for the hints during play. In one the buttons have several sizes and are flattened to ovals, in the other small rings touch them. The program knows these pictures by a checksum of 8 bytes each and the places of the buttons in them, and gives the new icons the same shape.
- The size and kind are kept in `ps5-buttons.txt` in the game's data folder, so that the next start changes them at once. `game.log` has a line for each changed picture.
- Some games keep all their pictures upside down. There the letters are looked for upside down, and the new icons are drawn that way too. An upside-down A looks like a V, so this takes A and Y, or all four.
- In a larger picture that holds many things (up to 2048 pixels wide), it looks for the four buttons as a set: round, of one size, each standing alone, and each with the right letter. In the usual green, red, blue and yellow the letters may be harder to see, because the colours have to agree with them. Only the buttons change, everything around them stays.
- Some games put letters and buttons into such a picture when they need them, so that it never holds all four. There two are enough, in their usual colours and with clear letters, when no other sign of that size has such a colour. If the picture is not compressed, its size and format are kept in `ps5-buttons.txt`, and a single button is enough from then on.
- A font can hold each button several times, once for each of its sizes and styles. In their usual colours up to four of each are taken, and when three of the letters are certain, the fourth only has to fit best. A compressed picture may have any width and height for this, because the graphics processor never draws into one (`rexglue-0.16.1.z-zzzzzzzzzz-button-fonts.patch`). Call of Duty: Modern Warfare 2 has such a font. Up to version 0.5.8 it was skipped.
- Three letters are enough when X or Y is one of them, in pictures of the same size with the button in the same place. Many menus never show the fourth. Once two letters of a kind are certain, a disc of the same size in the colour of a missing one is taken for it as well.
- Four buttons that touch each other are found when they stand in the cells of a grid, side by side in the order A, B, X and Y and in the usual colours. Two certain letters are enough there. A small picture of at least 64x32 points can be such a sheet too.
- Many games draw their menus with Scaleform, a player for Flash movies. The program finds this player in the game's code by its table of functions, or by the calls that fill the table in version 2. When the game opens a movie, the rest of it is read at once and changed in memory before the game sees it. The length of the movie stays the same, and so do the files.
  - A movie often holds the PlayStation buttons as well, each under a name such as `360_A` and `PS3_A`. They get each other's name, so the game asks for its A and gets the cross. This is done for A, B, X and Y only.
  - In a movie without them, each round shape is drawn small and compared with the letters. When letter and usual colour agree, a cross, circle, square or triangle is written in its place (`movie_shapes.cpp`).
- These three points are in `rexglue-0.16.1.z-zzzzzzzzzzzz-movie-buttons.patch`.
- LB, RB, LT and RT become L1, R1, L2 and R2 (`rexglue-0.16.1.z-zzzzzzzzzzzzzz-button-signs.patch`, `button_label.h`). The program reads the two letters on each plate, bright, dark, or as holes. A sign counts only when the other side, of the same size, is there too, and next to A, B, X and Y of the same game:
  - in a larger picture that holds the buttons. In a font, where each sign fills a cell of a grid, a sign may touch the one in the row below.
  - as a small picture of its own, when both sides and at least one of A, B, X and Y were seen.
  - in a movie, when the sign has a name with "360" or "Xbox" and nothing but LB, RB, LT, RT, Start or Back in it. There the letters are drawn over in the same place and colour. Start becomes three lines, and Back the outline of a touch pad.
- A button that is only a ring and a letter, with nothing between them, is found as well.
- Four more rules are in `rexglue-0.16.1.z-zzzzzzzzzzzzzzzz-named-buttons.patch`, made after Tomb Raider (2013), whose signs were all missed. None of them is only for that game:
  - Flash menus can name pictures outside of the movie, such as `button_icons/hud/button_b`. When a movie names A, B, X and Y this way in one folder, the game certainly has them. Then a single button in its usual colour and upright is enough, and so is a single very clear LB, RB, LT or RT. The names are only read, nothing in the movie changes.
  - A letter of 16 points or less is also compared with its exact edges and without its shading. This counts only for B, whose holes get lost at that size.
  - A bright ring, also one with a gap, around a dark space with a letter alone in it is a button. A lit disc in a ring is none, so the cross of a PlayStation 3 that some discs also hold stays.
  - LB and RB, or LT and RT, may be kept in two different formats. They only have to be of one size.
- The same patch holds four more rules, made after Ninja Blade, which showed the Xbox buttons everywhere:
  - The names of pictures inside a movie count too, such as `button_02_b.tga`. Two different ones are enough there, because each menu only holds the buttons that it needs.
  - A letter can be only a thin bright or dark line on a shining ground. It has to fit the colour of its button and be well ahead of the other three letters. A lamp without a letter in it stays.
  - Large glossy ovals of several heights are found as a row of exactly four, one of each colour, each with its own letter. The new icons get the same shape.
  - A button beside a word on a plain dark ground, such as "A Retry", is found when the movies name the buttons. Only the button changes.
- Three more rules in this patch were made after Banjo-Kazooie: Nuts & Bolts. There B, LT, RT and the signs over characters and vehicles kept the Xbox look:
  - Some games store their pictures with red and blue exchanged. Such buttons count as coloured too, when all of them are stored that way. So two are enough, and a letter that is hard to read, such as a tilted B, is taken for its colour.
  - On a tall sign for LT or RT the letters may stand low.
  - A button or sign can have something behind it or beside it: a spanner, a magnet, a face, an arrow. In a small picture only the round part in the usual colour is taken, with a clear letter in it, or the grey sign with its letters. What is beside it stays. Buttons that cover each other in part change together, or not at all. All this waits until the game's own buttons are known, and for a sign until both of its sides are.
- Six more rules in this patch were made after Forza Motorsport 4. On a console with version 0.6.0 it showed the Xbox buttons for the first six minutes, and kept some of them afterwards:
  - A can be olive instead of green. It counts as coloured beside a red or blue button, but not beside a Y of nearly the same colour, because on yellow signs all letters look alike.
  - The four buttons on a picture of the controller change together, also when they are slightly oval there. Three of them have to be clear and lie as on a controller, and the fourth has to fit in place and colour. The see-through body of the controller stays.
  - Tabs with the bare letters LB and RB beside an arrow, with no plate behind them, get a small sign with L1 and R1. The letters can also be holes in a light tab. This waits until the game's buttons are known and there are tabs of one size for both sides.
  - A game can have a picture for RB and none for LB. One side is enough when both of the other two signs are known in that size, or tabs for both sides.
  - One very clear sign is enough when it is a picture of the same size and format as the game's own A, B, X and Y. The first race asks for RT long before LT is shown.
  - Where an old sign was partly see-through, the new one lets the same ground show through.
- When one kind of button is known, a few letters are enough to change a picture. Such a picture could keep the one button that is hard to read. Now its row is looked at as a whole first. Portal 2 kept its red B when it was started a second time.
- Not found: a single button in a picture of a new kind, unless the movies name it, buttons that touch something else in a large picture outside of such a grid, tilted or grey ones in movies, buttons written as text, the arrows of Start and Back in pictures, because they can also mean the next page, the names of the sticks, controllers shown as a whole whose buttons are not clear enough, and pictures in films. Such a game looks as before, or has some new and some old icons.

Looked at on a Mac on 25 December 2026. The programs also build for the PS5 and pass their tests on Linux. On a console, version 0.4.4 left the Xbox buttons in Assassin's Creed II, because they are upside down. The repair for that, and the other games below, were not seen on a console yet.

| Game | Result of the search |
|---|---|
| Splinter Cell: Blacklist, without its own icons | All signs with A, B, X and Y that were seen had the new icons: pause menu, messages, skipping a film. The buttons on the picture of the controller, LB, RB and the others stayed |
| Assassin's Creed II | Small pictures, upside down. All four signs, in the menus, in the pause menu and in the first scene that asks for buttons. The signs in the corner of the screen in Florence were not reached |
| N3: Ninety-Nine Nights | One larger picture with the four buttons. Cross and circle in the menus and in the pause menu of the first mission |
| Batman: Arkham Asylum, without its own icons, first menus | Nothing changed, the Xbox buttons stayed |
| Forza Motorsport 3 | Small pictures, grey on white. Cross and circle in "Press A to start" and in the menus, when rewinding a race and in the pause menu |
| Halo 3 | Among the letters of its font, in a picture that grows while the game runs. Cross and circle in the menus. The white sign for Start stayed |
| Gears of War | One larger picture with the four buttons, with black letters. Cross, circle and triangle in the menus and in the pause menu. The hints during play are changed too: the triangle for looking at something was seen on the screen, the ovals were not |
| Rainbow Six: Vegas | One larger picture with the four buttons. Cross and circle in the menus and in the pause menu of the first mission |
| Call of Duty: Modern Warfare 2 | In its font of 512x1356 points, each button twice in two sizes, 16 in all. Cross in the main menu, in the campaign menu and in its question. The hints during play were not reached |
| Skyrim | In Flash movies, with the PlayStation buttons of the game itself. Cross and circle in the question at the start, in the journal and in its texts. LT and RT stayed |
| Mass Effect | In Flash movies, as shapes. Cross at "Talk" and "Continue", circle at "Resume" and "Back". Help texts still name A, X and Y as words, and a tilted Y and Back in the display during play stay |
| Red Dead Redemption | A small picture with four touching buttons, and small pictures. Square, triangle and cross in the start menu, cross at "Continue" |
| The Orange Box | Four touching buttons in a larger picture. Circle and cross in the menu of Half-Life 2 |
| Need for Speed: Most Wanted | Small pictures without colours. The first menus only have A and B. The program knows these two by a checksum of 8 bytes each, so circle and cross show from the first menu on. Up to version 0.5.9 they waited for a menu with Y. X is a square on the page for the name. LT, RT and RB there are small pictures of their own and stay |

On 29 December 2026 the search also went through menu pictures taken from the discs of games, on a Mac. The last column says what was then seen in the running game there. No console has shown these yet, except Banjo-Kazooie and Forza Motorsport 4 before their rules.

| Game | Result with the pictures from the disc | Seen in the running game |
|---|---|---|
| Portal 2, The Orange Box | The font of the buttons: A, B, X, Y, LB, RB, LT and RT. The arrows of Start and Back, LS and RS stay, and so does the picture of the controller in Portal 2 | Cross and circle in the menus, in Portal 2 on the second start too. All eight signs were changed, L1, R1, L2 and R2 were not reached |
| Resident Evil 5 | The picture with all signs: A, B, X, Y, LB, RB, LT and RT. Start, Back and the sticks stay | Cross and circle in the first questions. All eight were changed |
| Forza Horizon | 1,061 small pictures: the 17 with A, B, X, Y, LB, RB, LT or RT changed, in three styles, and no other one | Not run |
| Skyrim | 11 movies: LB, RB, LT, RT, Start and Back | L2 and R2 in the journal |
| Bayonetta | A sheet of 2048x2048 points with each of the four signs twice | Cross and circle in the menus and in the pause menu. L1, R1, L2 and R2 were changed and not reached |
| Tomb Raider (2013) | 966 small pictures: the 16 with A, B, X, Y, LB, RB, LT or RT changed, in two styles, and no other one. LS, RS, L3, R3, Start and Back stay | Cross and circle in all menus and in the pause menu. The hints during play were changed as pictures from the disc, and not reached in the running game |
| Ninja Blade | 542 pictures from the disc and its movies: the 20 with A, B, X, Y, LB, RB, LT or RT changed, and no other one. The controllers, Start, Back, the sticks and the orange arrows stay | Cross and circle in the menus and the first questions, square and triangle at "Attack!", cross at "Retry". The large ovals, L1, R1, L2 and R2 were not reached |
| Banjo-Kazooie: Nuts & Bolts | 937 pictures of the game's memory: the ones with A, B, X, Y, LB, RB, LT or RT changed, also the seven with something attached and three that cover each other, and no other one. LS, the cross of arrows, Start, Back and the controllers stay | Cross, circle, square and triangle in the menus. The signs over characters and vehicles, and L2 and R2 in the workshop, were not reached. The title screen shows the green A on the first start, until two buttons were seen |
| Forza Motorsport 4 | 1,398 menu pictures: the ones with A, B, X, Y, LB, RB, LT or RT changed, also the tabs and the controllers with large enough buttons, and no other one. The sticks, the cross of arrows, Start and Back stay | Cross, circle and triangle in the first menus, in the questions, in the pause menu and during the race, all four on the controller, R2 at "Accelerate". The tabs were not reached, they come after a whole race. The title screen shows the olive A on the first start, until two buttons were seen |

Among 1,192 pictures saved while other games ran, nothing was taken for LB, RB, LT or RT that is not one.

The rules made after Tomb Raider were compared with those before. In 944 pictures of Forza Horizon the only difference was one more LB or RB that is right. Of 6,336 round signs drawn for the test in 16 fonts, with 43 letters, digits and other signs, 444 of 576 buttons were read right in place of 410, and 141 signs were taken for a wrong letter in place of 139. Nearly all of those are a V upside down or a T, which the rules for colours and for several letters keep out.

The search took 0.1 to 0.2 seconds in all in a run of one to three minutes, and at most 0.05 seconds at once, when it found the buttons in N3.

In 2,586 pictures (small pictures of Blacklist and drawn letters and digits), each of the 62 buttons was recognised as the right letter. In 1,000 larger pictures made for the test from other signs, letters and digits, 600 of them in the four button colours, no set was found by mistake, neither upright nor upside down. Of 300 with real sets, 283 were found.

The rule for fonts was compared with the one before it on 1,235 pictures saved from games, and the only difference was the font of Call of Duty. In pictures made for the test with eight signs, each colour twice, 384 of 392 real sets were found. Of 1,206 with wrong signs, 55 were taken by mistake, nearly all of them with three right letters and one wrong sign. 48 of the 55 come from letters that the older rule accepts as well.

The rules since version 0.5.9 build 23 were compared with those before on 1,598 sheets made for the test, and took exactly the same signs. In 537 pictures saved from Red Dead Redemption, Need for Speed and The Orange Box, two sheets were found, both right. The nine shapes with buttons in the movies saved from Mass Effect reached 0.81 to 0.97 and nothing else more than 0.51, the limit is 0.7. In 37 movies of Skyrim one other round sign with an X reached 0.87 and stayed because of its colour. All five games were seen on a Mac on 28 December 2026, not on a console yet.

**No picture waits for the search.** Up to version 0.5.9 the graphics thread looked through each new picture itself. In two logs of Bayonetta on a PS5 its longest pauses were 450 and 250 ms, and the search took 409 and 246 ms of them. `rexglue/rexglue-0.16.1.z-zzzzzzzzzzzzz-button-helper.patch` gives pictures of more than 128 pixels to a thread of its own. That thread only reads a copy. The graphics thread puts the new buttons in at the start of a later picture, and only when the game's memory still holds exactly the bytes that were copied, so a picture that the game changed or gave away meanwhile stays as it is and is looked at again. The Xbox buttons can be seen for a moment the first time, until the search is done. `gpu.xenos.ps5_button_icons_helper=false` in `settings.txt` brings back the old way. The search itself found the same buttons as before in 501 pictures, and needs 73 in place of 89 ms on a Mac for the largest one of Bayonetta. This was not played on a console yet.

**The switch.** "Show PS5 buttons in place of Xbox buttons" on the Make .pkg page is on for every game. Turned off, it writes `gpu.xenos.ps5_button_icons=false` to `settings.txt`, and the next `.pkg` shows the Xbox buttons. It also turns off the icons made by hand for Batman and Blacklist. For those two the search is never used. A program that was built before this was added has to be built again.

Batman: Arkham Asylum draws its button icons as shapes in Flash movies. `5343080B-icons.cpp` replaces those shapes in memory when the game opens a movie, so the game's files stay as they are. The page with the controls shows a PS5 controller. The sign for skipping a film is a small texture and is replaced when the game unpacks it. To find it, the file holds a fingerprint of 16 bytes of that texture, and nothing else from the game.

Splinter Cell: Blacklist keeps its icons as small pictures with names. `555308B6-icons.cpp` knows them by name and draws the new icon over the pixels when the game reads one, in the place and size of the old one. The pictures of the controller in the pause menu and the manual are drawn anew too. The lines around the one in the pause menu were made for the Xbox controller, so some do not lead to the right place. The icon next to each text is right.

- "Back" is shown as the touch pad, because that is the button that takes its place on the PS5.
- Words such as "Xbox LIVE" and "Press Start" stay, and so does everything in recorded films. In Blacklist the names of the buttons in words stay too, and the small buttons in two screenshots of the manual.
- The icons are based on [PS5 Button Icons and Controls](https://zacksly.itch.io) by Zacksly, licensed under [CC BY 3.0](http://creativecommons.org/licenses/by/3.0/). They were changed: turned into shapes, with a dark background, and some were put together from two.

Batman was looked at on a Mac (save list, main menu, options, page with the controls and the sign for skipping), and played on a PS5 with the new icons on 25 December 2026. Blacklist was looked at on a Mac: pause menu with the controls, the signs at the bottom, a message, and two signs during play. It was played on a PS5 with the new icons in version 0.4.3, on 25 December 2026. **Not looked at: the manual.**

## Tested on 24 December 2026

Two real games, each from the disc image to a checked `.pkg`, with nothing chosen by hand. Both images have the same SHA-256 before and after. **These packages were not run on a console.**

| Game | Known fixes | What happened | Time |
|---|---|---|---|
| Batman: Arkham Asylum | Switched off for the test | Found and repaired both code problems by itself, with the same values that were found by hand before | 19.5 minutes, 7.24 GB |
| Batman: Arkham Asylum, again in the same project | On | Added the fix for light and shadows, used the unpacked files again | 9 minutes, 7.24 GB |
| N3: Ninety-Nine Nights | On | Added the speed limit, no repair needed | 5 minutes, 5.73 GB |

All 148 core tests pass. The interface test for this page has not run, because macOS wants someone at the Mac to allow it first. The page was checked by drawing it without a window.

### The repairs for every game, on a Mac

Scripted runs with the same start each time, pictures compared by eye.

| Run | Result |
|---|---|
| Batman, first real-time scene, strips on, before | Characters too dark, no shadows on the floor |
| The same with the change for depth | Light and shadows as with the strips off, and the smoother edges stay |
| N3, first battle, same change | Looks as before. It writes no depth from shaders, although it draws in strips too |
| N3, first battle, without its own limit | 38 to 40 pictures and steps a second, 30 in the menus |
| The same with **Hold at 30 pictures a second** | 30.0 all the time |

Both games also went from the disc image to a checked `.pkg` for the PS5 with these changes and without their own fixes: Batman in 13 minutes, N3 with the switch on in 5. **Neither was run on a console yet.**

### Old data and reading back, on a Mac

The first film of Rainbow Six: Vegas, looked at on pictures of each run:

| Version | Runs | Picture |
|---|---|---|
| Without the repair of old data, `none` | 3 | White in all three |
| With the repair, `none` | 3 | Right in all three |
| With the repair, `auto` | 2 | Right in both, 0.3 MB copied in 5 seconds |

Two other games with the repair, one run each of about two minutes, compared in play:

| Game | `auto` | `none` | Copied in 5 seconds with `auto` |
|---|---|---|---|
| N3: Ninety-Nine Nights | 23.1 pictures a second | 23.1 | 2.4 MB |
| Batman: Arkham Asylum | 16.3 pictures a second | 16.4 | nothing |

The pictures of both games look the same with both settings. Splinter Cell: Blacklist was only looked at in its menus with `auto`, where it copied 88 MB in 5 seconds at 30 pictures a second.

The test program of `xrecomp360-ps5-runtime/rexglue` checks reading back as well, on Linux with the PS5 files for memory. **It was not run on a console yet.**

For light, shadows and speed only N3 and Batman were tried. The hint from `game.log` was tested with made-up lines that follow these numbers, and gives no alarm for the real log of Batman.
