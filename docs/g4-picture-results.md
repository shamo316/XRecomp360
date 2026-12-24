# G4 results: N3 with graphics on

Date: 2026-12-23. Mac: Apple silicon, macOS 27.3. ReXGlue 0.15.0 (`0a5135fa`), Vulkan through MoltenVK, 1280 by 720 window.

**N3 draws its title screen, menus, movies and first battle on this Mac. No fix was needed. Sound was muted, and only a simulated controller was used.**

| Run | Build | Length | Result |
|---|---|---|---|
| g01 | RelWithDebInfo | 45 s | Window opens, opening movie plays |
| g02 | RelWithDebInfo | 100 s | Title screen, main menu, new save, character select |
| g03 | RelWithDebInfo | 170 s | "Start mission?" appears. Its default answer is No, which the script chose each time |
| g04 | RelWithDebInfo | 260 s | Mission starts: movie, loading screen, scene, battle with several hundred soldiers, pause menu |
| g05 | Release | 240 s | Walks, attacks, reaches a combo of 6 and a later in game scene. No kill was scored |

No run crashed. All ended with exit code 0 when asked to stop.

This also explains the stop at character select in `g3-boot-results.md`: it was the wrong buttons.

## Speed

| Where | Frames per second |
|---|---|
| Title and menus | 30 |
| Crowded battle, RelWithDebInfo | 22 to 24 |
| Crowded battle, Release | 22 to 26 |
| Battle with few soldiers in view, Release | up to 40 |

The Release build was not clearly faster in the crowd. The cause was not found. In a short sample the game's thread spent much of its time in `sub_823AFA60` and `sub_823A8B88`, which looks like waiting for the graphics work. Whether game speed changes with 40 frames per second was not checked, nor how fast the console runs these scenes.

## Possible faults

- Some shields and shoulder parts of soldiers are plain black. There was no console picture to compare with, so this may be how the game looks.
- MoltenVK warns that Metal cannot blend one surface format (`R32_UINT`), first seen when the mission loads. No visible effect was identified.
- When stopping during play, the game thread takes more than 2 s. The exit is still clean.

## Not tested

Sound, a real controller or keyboard, loading a save, finishing a mission, other characters.

## Files

- `TestProjects/n3-boot/play.command` starts the Release build for playing by hand, with sound. Saves go to `play/user` there.
- `rungfx.sh` repeats a run and takes pictures of the game window only. Pictures are in `runs`.
- They contain game content, so do not publish them.
