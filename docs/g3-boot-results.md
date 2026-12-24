# G3 results: N3 started with graphics off

Date: 2026-12-23. Mac: Apple silicon, macOS 27.3. ReXGlue 0.15.0 (`0a5135fa`), built from source, RelWithDebInfo.

**The recompiled N3 starts and reaches its main loop on this Mac. No fix was needed. Nothing was drawn, so this says nothing about pictures. Sound was muted, so nobody has heard it either.**

## What happened

| Run | Length | Result |
|---|---|---|
| 04, full trace, no input | 15 s | Loads the title screen resources, shaders and sound lists. Opens the publisher logo movie, the developer logo and the opening movie |
| 05, no input | 240 s | Opening movie runs to its end (143 s). Then the title screen: 1,792 main loop passes in 60 s, 30.0 per second, one frame per pass. Then the second intro movie, as on an idle console |
| 06, simulated controller | 120 s | Start skips the movie. A message box, then a new save file is written, then the character select screen |
| 07 and 08, simulated controller | 200 s and 180 s | Stay on character select at 30.0 frames per second |

No run crashed, and every run ended with exit code 0 when asked to stop.

## How the main loop was identified

`sub_8223D770` runs `sub_8223FE70` in a loop until a quit flag is set. A hook counts those calls, another counts calls to the function that calls `VdSwap` (`sub_823AA520`). The opening movie plays inside the first pass, so the count stays at 1 until it ends.

## Open points

- **Character select:** about 100 blind button presses did not get past it. Without a picture it is not known whether the buttons were wrong or something is stuck. No mission has been loaded.
- **Missing functions:** no run logged a call to a stub. The four stubs that N3 imports may still matter later in the game.
- **Processor use:** one core is fully busy. Part of it is the game polling while it waits. Not examined.
- **Stopping:** in the longer runs with input, the game thread took more than 2 s to stop and ReXGlue logged a warning. The exit was still clean.
- The first try failed because a game started with ReXGlue insists on a window. The test project has a switch for running without one (`N3_NO_WINDOW`).

## Files

- Test project: `TestProjects/n3-boot`, ignored by Git. It holds generated game code, so it must not be published. The counters and the simulated controller are in `src/n3_hooks.cpp`.
- To repeat a run: `TestProjects/n3-boot/run.sh <name> <seconds>`. Logs go to `TestProjects/n3-boot/runs/<name>`.
