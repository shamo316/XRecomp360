# Phase 3 results

Date: 2026-12-23. Mac: Apple silicon, macOS 27.3, Xcode 27.3. ReXGlue 0.15.0, commit `0a5135fadf3befbf7782a7417cef68c730c5b443`.

**The app now shows what is inside a game, which functions it has and what is missing, and lets you add your own code. Two unrelated games went through it. No game has been started, so nothing here says that a game works.**

## Commands

| Command | Result | Output |
|---|---|---|
| `swift test` | 116 tests, none failed. Two run only when asked: the source build of ReXGlue, and the one for a real game | `logs/swift-test.log` |
| The real game test, once with N3 and once with Batman: Arkham Asylum | Both passed, in 58 s and 376 s | |
| `tools/build.sh Release` and `Debug` | Succeeded | `logs/xcodebuild-Release.log`, `logs/xcodebuild-Debug.log` |
| `tools/uitest.sh` with the N3 disc image | 7 of 9 passed at first. In the other two, the test tool could not send a key press. Both passed when repeated without a change | `logs/phase-3/uitest.log`, `logs/phase-3/uitest-repeat.log`, pictures in `logs/phase-3/screenshots` |

## Milestones

| # | Result |
|---|---|
| 3.1 Function import | Passed. The app refuses a list that does not match codegen's own count |
| 3.2 `xexinfo` helper | Passed for a made up file, N3 and Batman |
| 3.3 Function table | Passed with an AppKit table. With Batman's 54,234 rows, a scrolled frame took 4 ms in the middle and 15 ms at most, and a search or sort at most 0.13 s. Measured on the table alone, in a small test program |
| 3.4 Status rules | Passed. A test goes through every combination of facts without a recorded test, and none gives Tested |
| 3.5 Compatibility | Passed. Twelve categories, each with sources, notes and tests |
| 3.6 Hooks | Passed. All five templates build. A hook stayed after new project files, a new codegen and a new build |
| 3.7 Releases and DLLs | Passed with made up files only. **No real second release or DLL has been tried** |
| 3.8 Profiles | Passed. N3's four public hints are the first profile. ReXGlue 0.15.0 finds these functions without it |
| 3.9 Second game | Passed with Batman, see below |
| 3.10 Reports | Passed. Both reports in both formats, for both games |

## The two games, from their disc images

| | N3 | Batman |
|---|---|---|
| Functions, the same as codegen's count | 13,853 | 54,234 |
| Imported console functions | 162 | 295 |
| Of these, stubs in ReXGlue | 4 | 30 |
| Functions that need an implementation | 5 | 39 |
| Hints needed | None | Two |
| Release build with a hook | 41 s | 334 s |
| Disc image | Same SHA-256, size and date as before | Same SHA-256, size and date as before |

Batman needed no change to the app. It needed two hints, which the app keeps in the project:

- `0x82864FC8` is a function start. Codegen reported an unresolved call to it, and the Recompiler page has a button for this.
- `0x82B66588` has a size of `0x3848`. Without it, codegen succeeded and the compiler then missed a label. The app shows that error, but the size had to be worked out by hand.

The projects were in temporary folders. Your own projects were not opened.

## Differences from the plan

- The size of a function comes from its generated body, not from the debug log.
- Imports and compatibility have no tables of their own. They are worked out from the executable's record, notes and tests.
- Hints go into `config` files in the project, which the manifest includes. RecompStudio still never edits an imported project's manifest.

## Limits

- A stub or a function "with code" is what ReXGlue's source says. Nobody has tested these functions with a game here.
- The list of what ReXGlue implements exists for 0.15.0 only. For another version the app says that it does not know.
- Only direct calls are listed. Calls through a pointer are not.
- Hooks work in the main executable, not in DLL modules. ReXGlue documents no way for those.
- The app has no template for writing a missing console function. It recognises one that you write with `REX_EXPORT`.
- ReXGlue cannot combine several releases with DLL modules in one project.
- An existing project is upgraded when it is opened, after a backup of its database is made next to it. Earlier versions of the app cannot open it afterwards.
- Not clicked in a test: saving a report or profile, applying a profile, adding a release or a DLL, editing a hint and saving a note. The services behind them are tested.
