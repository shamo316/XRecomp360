# From a game to a .pkg with one button

The button is on the page **Make .pkg**, on which the app opens. The pages under **Step by Step** in the sidebar do the same work one step at a time.

`Services/ReXGlue/AutomaticPackager.swift` runs the same steps as the pages, one after the other. It never writes code that ReXGlue calls wrong, and it checks that each repair worked.

## What it does by itself

| Situation | What the app does |
|---|---|
| New game | Makes the project, names it after the file without additions such as "(USA, Europe) (En,Fr)", picks an app id, reads the executable |
| No icon was chosen | Draws the picture for the PS5 library from the game's own picture and the project's name, see below |
| A game with a profile in the app (`SDKData/profiles`) | Adds its function hints and its fixes, only for exactly the same code and a tested ReXGlue version. Own hooks of the project stay |
| ReXGlue reports a branch to a place in no function | Adds a function start there and generates again. If there turns out to be no code, it takes the hint back and stops |
| ReXGlue ends a function too early. It does not report this, and the compiler fails much later | Finds jumps out of a function right after code generation, and lets the function go on to the start of the next one |
| The build stops without an error in the code | Tries once more. What was compiled is kept |
| Another build uses the Linux system | Waits for it, and leaves the system on for it afterwards |
| The game was unpacked before | Uses the files again, unless the image changed. A game folder is always copied again |

The tools for this come from the setup on the same page, see [ps5-setup.md](ps5-setup.md).

## The game in the PS5 library

The name under the picture is the project's name, or the one on the **PS5 Builder** page. The picture is made each time a package is made:

- Games from about 2009 on carry a file `nxeart` with a picture of 420 by 320 pixels. It fills the tile, with the name below.
- Other games have a picture of 64 by 64 pixels in the executable. It is shown larger in the middle, above the name.
- If neither can be read, the tile holds the name alone.

An icon chosen on the **PS5 Builder** page is used as it is. The pictures come from the game file of the person who makes the package. They stay in that project, and none of them is in this repository or the app.

A file name such as `game.iso` or the number of a package says nothing, so the project then takes the title in the game itself. Reading that needs ReXGlue, so it works after the first setup.

## After a crash on the console

A game can reach a function through a pointer only. ReXGlue notices when the game calls it, writes "Call to invalid or unregistered function" to `game.log`, and stops. **Repair from game.log…** reads these addresses, adds the functions and makes the package again.

## What it cannot do

- See how a game plays. Wrong graphics, wrong speed, stutter and most crashes need a person who looks, and a fix written for that game. Such a fix can then go into a profile, and is automatic from then on.
- Games that need DLL files. It stops before the build when the game cannot start without them, and warns when there are more program files.
- Instructions that ReXGlue cannot translate. It warns.

## A fix in a profile

`hooks` in a profile names a `.cpp` file next to it, the functions it hooks, and the ReXGlue versions it was tested with. The app adds the file to `src/<project>_hooks.cpp`. Only files that come with the app are used, never code from a profile that somebody sent. A file holds addresses and code of our own, and nothing from the game.

## Tested on 24 December 2026

Two real games, each from the disc image to a checked `.pkg`, with nothing chosen by hand. Both images have the same SHA-256 before and after. **These packages were not run on a console.**

| Game | Known fixes | What happened | Time |
|---|---|---|---|
| Batman: Arkham Asylum | Switched off for the test | Found and repaired both code problems by itself, with the same values that were found by hand before | 19.5 minutes, 7.24 GB |
| Batman: Arkham Asylum, again in the same project | On | Added the fix for light and shadows, used the unpacked files again | 9 minutes, 7.24 GB |
| N3: Ninety-Nine Nights | On | Added the speed limit, no repair needed | 5 minutes, 5.73 GB |

All 148 core tests pass. The interface test for this page has not run, because macOS wants someone at the Mac to allow it first. The page was checked by drawing it without a window.
