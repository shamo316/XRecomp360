# Phase 1 results

Date: 2026-12-23. Mac: Apple silicon, macOS 27.3, Xcode 27.3. All test files were made up. **No real game has been tried.**

## Commands

| Command | Result | Output |
|---|---|---|
| `swift test` | 44 of 44 passed, no warnings | `logs/swift-test.log` |
| `tools/build.sh Debug` | Succeeded | `logs/xcodebuild-Debug.log` |
| `tools/build.sh Release` | Succeeded | `logs/xcodebuild-Release.log` |
| `tools/uitest.sh` | 5 of 5 passed | `logs/uitest.log`, pictures in `logs/screenshots` |

The build shows no warnings about this project's code. It does show messages about Xcode's own iPhone tools being out of date on this Mac, and a notice that App Intents are not used. Neither affects the app.

## Acceptance list (roadmap 2.10)

| # | Item | Result |
|---|---|---|
| 1 | Tests and builds | Passed |
| 2 | Create, quit, reopen, same details | Passed in an automated test. Not tried by hand yet |
| 3 | Separate data, and three kinds of game files | Passed. Disc images were tested in the core only, not through the window |
| 4 | Import leaves the folder unchanged | Passed. Every file is compared before and after |
| 5 | Clear message for a wrong file | Passed. The message was out of view at first and is now always visible |
| 6 | Very large file does not freeze the window | Passed with a 12 GB file, including Cancel |
| 7 | Light and dark | Passed, by looking at the pictures. Light was checked on the dashboard, Projects, the project form and Logs |
| 8 | Every button does what it says | Most were clicked in tests. Not clicked, only read in code: Show in Finder, Copy Shown Entries, Copy Details, and choosing between several manifests. The first two would disturb the Mac's Finder and clipboard |
| 9 | No statistic that was not measured | Passed |
| 10 | README and dependencies | Written |

The smallest window, 900 by 612 points, was also checked.

## Differences from the plan

- Hardened Runtime is on in Release only. Xcode leaves it out of Debug builds that are signed for one Mac.
- `AppSection.swift` and `FilePicker.swift` are extra files that the plan did not list.
- UI tests turn off Xcode's screen recording, because it records the whole desktop.
