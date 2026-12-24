# Why N3 lags in big battles

Date: 2026-12-24. Mac: Apple silicon, ReXGlue 0.15.0 (`0a5135fa`), Vulkan through MoltenVK. The game build used for playing was not changed.

**The graphics processor is the limit. Soldier data is copied to graphics memory between draws, and each copy cuts the picture into another pass. A crowded picture takes about 43 ms of graphics time. 30 pictures a second allow 33 ms.**

## A played session

From the start of the mission to closing the game: 148 readings of 5 s: 89 (60%) below 29 frames per second, 44 (29%) below 25, lowest 18, highest 40. The drops come and go with the scene. The log has no error or warning in the slow parts. The lag was in big battles.

## Measurements

The first battle was run again with the sound off and the character standing still, 20 s measured in each run.

| Run | Frames per second | Graphics time per frame |
|---|---|---|
| Normal settings | 22.8 | 43.8 ms |
| Memory export readback off | 22.9 | 43.4 ms |
| Occlusion queries off | 22.9 | 43.4 ms |
| Other render path (`fsi`) | 15.7 | 65.7 ms |

The last three runs had the PS5 thread's Linux VM using about 7 processor cores, the first only 1. The speed was the same, so other work on the Mac is not the cause. A run at double resolution was still in another scene and is not used.

One crowded frame has about 1000 draws, 1.7 million vertices, and 10 MB copied from game memory. A recording of the graphics timeline shows:

- About 180 passes per frame. In the frame examined, 141 of them directly follow a copy from game memory and nothing else.
- Pixel work 27 ms, vertex work 11.4 ms, copies and compute 2.5 ms. The pixel and vertex work hardly overlap, although this kind of processor can normally do both at once.
- The main scene alone is cut into dozens of passes. Most of them draw little, but still take 0.1 to 0.4 ms.

## Cause in the toolkit

`VulkanSharedMemory::UploadRanges` in `src/gpu/xenos/vulkan/shared_memory.cpp` calls `SubmitBarriers(true)`, which ends the current pass whenever a draw needs new data from game memory. The next pass loads the whole picture and depth again and stores them again (`LOAD_OP_LOAD`, `STORE_OP_STORE`). Apple's graphics processor works in tiles, so this is expensive for it.

## Suggested fix (built in a separate copy, see the test below)

Collect the copies and run them before the passes of the same submission, when no earlier draw in it has used that memory. Otherwise keep today's behaviour. The passes can then stay joined.

- It belongs in the toolkit, not in N3's project, so every game with this pattern would gain.
- The risk is a draw seeing data that is too new, which would show as flickering or wrong models. It needs a picture comparison with N3 and the second game.

## PS5

The same toolkit code runs there, so the passes would be cut in the same way. We expect it to cost much less: the PS5's graphics processor does not work in tiles, and it is more powerful on paper. This is reasoning, not a measurement. The copies still force waits between draws, so the fix should help there too, but it is not needed before the first N3 try. That try should record the graphics time per frame.

## Test of the fix, 24 December 2026

Built in `TestProjects/lagfix`, a separate copy of the toolkit and of the N3 project. Same battle, same 20 s, sound off, RelWithDebInfo build. Before and after use the same program with the new setting `gpu.vulkan.early_uploads` off and on.

| | Frames per second | Graphics time per frame | Passes per frame |
|---|---|---|---|
| Before | 22.9 | 43.5 ms | 183 |
| With the fix | 39.4 | 24.3 ms | 39 |
| With the fix and a limit of 30 | 30.0 | 29.6 ms | 42 |

The graphics time in the last row is higher than in the second. The graphics processor probably runs slower when it has time to spare, but its clock was not measured.

**Game speed follows the frame rate.** The same moment of the battle appears at about the same frame count at 23 and at 40 frames per second. So the lag was slow motion, and 40 is too fast if the game was made for 30, as its menus suggest. The N3 copy therefore holds the main loop at 30 (`N3_FPS`, 0 turns it off). This limit is in the N3 project, not in the toolkit.

**Pictures.** About 350 pictures over 42 s of the battle in each of two runs with the fix, one standing still and one walking through the crowd and attacking. A sample of about 25 from each run was looked at, and a comparison of every picture with its neighbours was used to look for flicker. No flicker, missing or wrong models were found. The same moment before and after looks the same apart from small differences in timing (`n3-before-after.png`). Pictures were taken about 8 times a second, so a fault lasting one frame could be missed.

The Release build with the fix held 30.0 for the last 45 s of a 145 s run, with no error in the log.

**Not tested:** other missions and characters, movies and menus beyond the start of the game, a second game, the toolkit's own tests, and the PS5. There was no kill in these runs, so effects of heavy fighting were hardly seen.

The change is in `n3-lag-early-uploads.patch`. To play it: `TestProjects/lagfix/n3/play.command`.

Tools: `cnt.sh` and `cnt.py` in `TestProjects/n3-boot`, runs `p01` and `c_*`.
