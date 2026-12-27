# XRecomp360: development roadmap

Date: 23 December 2026. Read `architecture.md` first. Section numbers below such as "A6.5" refer to it.

## 1. Overview

XRecomp360 is for **any Xbox 360 game**. N3: Ninety-Nine Nights is the first test case, not the target the phases are built around. The app gives every game the same tools. It does not promise that every game will run, because each one can need its own fixes (A4).

| Phase | Result you can use | Depends on | Confidence |
|---|---|---|---|
| 1 | A real Mac app that creates, saves and reopens projects | Xcode, already on the Mac | High |
| 2 | Run ReXGlue on a game from the app and see its real output | SDK v0.15.0 and Mac checks 4 to 6; checks 1 to 3 passed | High for the app and test files, medium for real games |
| 3 | Function table, missing-function report, hooks, compatibility tracking, game profiles | Phase 2, legal copies of at least two games | High |
| Game track | A chosen game boots, then renders, on the Mac. N3 goes first | Phase 2, helped by Phase 3 | **Low for any single game. This is research** |
| 4 | Documented PS5 design and a proven or rejected prototype | Phase 3 | Medium |
| 5 | Experimental PS5 runtime, tested with a small program and then one game | Phase 4, a project decision, a console | **Low. This is research** |

Rules for every phase:

- A phase ends only when all its acceptance checks pass on the Mac, and the results are written down.
- The next phase does not start early.
- No game name, title ID, checksum or address appears in app code. A test checks the source for this. Samples in tests are made up.
- There are no calendar dates here. The app phases are predictable. The game and PS5 tracks depend on problems nobody has found yet, so they have stop points instead.

## 2. Phase 1: the working app

### 2.1 Scope

**Included:** app shell, sidebar, dashboard, project creation, import, editing, persistence, file selection, logging, settings and tests.

**Not included:** running ReXGlue, CMake or any other tool; reading the XEX beyond its first four bytes and checksum; any PS5 function. Do not add buttons for these.

### 2.2 Project setup

- App target `RecompStudio`, bundle ID `com.recompstudio.app` (a placeholder, easy to change before release), macOS 14.0, arm64, Swift 6 language mode.
- App Sandbox off. Hardened Runtime on. Signed to run locally.
- `Package.swift` defines library `RecompStudioCore` with `path: "RecompStudio"` and `sources: ["Models", "Services"]`, plus a test target in `Tests/RecompStudioCoreTests`. It links the system SQLite library.
- The app target holds `App`, `Views`, `ViewModels` and `Resources`, and depends on the local package.
- Create the project in a new folder. Add `ThirdParty/`, `.build/`, `DerivedData/` and `*.xcuserstate` to `.gitignore`. Leave the existing `ThirdParty/rexglue-sdk` alone.
- No outside Swift packages in Phase 1.

### 2.3 Files to write

```
RecompStudio/App/
  RecompStudioApp.swift        scene, menu commands, Settings scene
  AppEnvironment.swift         creates the services once and injects them
RecompStudio/Models/
  Project.swift  ProjectDraft.swift  ProjectSummary.swift
  GameSource.swift  SourceFile.swift  LogEntry.swift  Availability.swift  AppError.swift
RecompStudio/Services/ProjectManager/
  ProjectStore.swift           actor: create, import, open, save, list, remove
  LibraryDatabase.swift  ProjectDatabase.swift
  SQLiteConnection.swift  Migrations.swift
  PathValidator.swift  GameSourceDetector.swift  FileFingerprinter.swift  RexManifestReader.swift
RecompStudio/Services/Logging/
  AppLogger.swift  LogFileWriter.swift
RecompStudio/ViewModels/
  AppModel.swift  DashboardModel.swift  ProjectsModel.swift
  ProjectEditorModel.swift  LogsModel.swift  SettingsModel.swift
RecompStudio/Views/
  RootView.swift  SidebarView.swift  DashboardView.swift
  ProjectsView.swift  ProjectEditorView.swift  ProjectDetailView.swift
  LogsView.swift  SettingsView.swift  NotBuiltYetView.swift
  Components/  WarningPanel.swift  StatTile.swift  PathField.swift  StatusBadge.swift
Tests/RecompStudioCoreTests/
```

Create folders for later services only when their phase starts. Empty classes would look like finished features.

### 2.4 Main types

```swift
public enum Availability<Value: Sendable>: Sendable {
    case available(Value)
    case unavailable(reason: String)   // shown as text, never as 0
}

public enum ProjectOrigin: String, Codable, Sendable { case created, importedReXGlue }

public enum GameSourceKind: String, Codable, Sendable { case folder, package, discImage }

public struct GameSource: Sendable, Equatable {
    public var kind: GameSourceKind
    public var url: URL
}

public struct Project: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var displayName: String        // free text, any game
    public var rexName: String            // identifier used by ReXGlue
    public var details: String
    public let origin: ProjectOrigin
    public let folder: URL                // the XRecomp360 project folder
    public var rexProjectFolder: URL?     // set for an imported project
    public var gameSource: GameSource?
    public var entrypointPath: String?    // inside the source, usually default.xex
    public var outputFolder: URL
    public let createdAt: Date
    public var updatedAt: Date
}

public struct SourceFile: Sendable, Equatable {
    public var url: URL
    public var byteCount: Int64
    public var modifiedAt: Date
    public var sha256: String?            // nil for a package or disc image
    public var recordedAt: Date
}

public protocol ProjectStoring: Sendable {
    func list() async throws -> [ProjectSummary]
    func create(_ draft: ProjectDraft) async throws -> Project
    func importReXGlueProject(at folder: URL) async throws -> Project
    func open(_ id: UUID) async throws -> Project
    func save(_ project: Project) async throws
    func removeFromLibrary(_ id: UUID) async throws
    func activeProjectID() async throws -> UUID?
    func setActiveProject(_ id: UUID?) async throws
}
```

`AppError` carries a title, an explanation, a suggested action and optional technical details (A9).

### 2.5 Database

Library file, `~/Library/Application Support/RecompStudio/library.sqlite`:

```sql
PRAGMA foreign_keys = ON;
CREATE TABLE library_project (
  id TEXT PRIMARY KEY,
  display_name TEXT NOT NULL,
  folder_path TEXT NOT NULL UNIQUE,
  last_opened_at TEXT
);
CREATE TABLE app_state (key TEXT PRIMARY KEY, value TEXT NOT NULL);  -- active project
PRAGMA user_version = 1;
```

Project file, `<project folder>/recompstudio.sqlite`:

```sql
PRAGMA foreign_keys = ON;
CREATE TABLE project (
  id TEXT PRIMARY KEY,
  display_name TEXT NOT NULL,
  rex_name TEXT NOT NULL,
  details TEXT NOT NULL DEFAULT '',
  origin TEXT NOT NULL CHECK (origin IN ('created','importedReXGlue')),
  rex_project_path TEXT,
  game_source_path TEXT,
  game_source_kind TEXT CHECK (game_source_kind IN ('folder','package','discImage')),
  entrypoint_path TEXT,         -- relative to the source
  output_folder_path TEXT NOT NULL,
  sdk_version TEXT,             -- read from an imported manifest, otherwise NULL
  sdk_commit TEXT,              -- NULL until Phase 2
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE source_file (
  id INTEGER PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES project(id) ON DELETE CASCADE,
  role TEXT NOT NULL CHECK (role IN ('entrypoint','gameImage')),
  path TEXT NOT NULL,
  byte_count INTEGER NOT NULL,
  modified_at TEXT NOT NULL,
  sha256 TEXT,                  -- NULL for a package or disc image
  recorded_at TEXT NOT NULL,
  UNIQUE (project_id, role)
);
CREATE TABLE event (
  id INTEGER PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES project(id) ON DELETE CASCADE,
  at TEXT NOT NULL,
  level TEXT NOT NULL,
  message TEXT NOT NULL
);
PRAGMA user_version = 1;
```

Dates are ISO 8601 in UTC and shown in local time. The app refuses to open a file with a newer `user_version` and explains why.

The project file is the authority. If the library is lost, "Open existing project" on a folder adds it back.

### 2.6 Rules for creating a project

1. The display name must not be empty. Any characters are allowed.
2. The ReXGlue name must match `^[A-Za-z][A-Za-z0-9_]*$`. The app suggests one from the display name, and the user can edit it. Take the part before the first " - ", make it lowercase and remove other characters. If the result starts with a digit, put `game_` in front.
3. The user chooses a game source of one of three kinds:
   - **Folder:** `default.xex` is filled in if it is there, matching any letter case. The user can choose another executable inside the folder.
   - **Package:** a file whose first four bytes are `CON `, `LIVE` or `PIRS`.
   - **Disc image:** a file with the text `MICROSOFT*XBOX*MEDIA` at one of the positions the SDK checks (section 2.12). For a package or disc image, the executable path defaults to `default.xex` and is marked "not checked yet", because reading inside is Phase 2.
4. In a folder, the executable must exist, be readable and start with `XEX2` or `XEX1`. If not, say what was found. An original Xbox file (`XBEH`) gets its own message, because those games are not supported. Do not try to repair or convert anything.
5. The executable's checksum is calculated in 1 MiB pieces off the main thread, with a cancel button.
6. The project folder must be empty or new. It must not contain, or be inside, the game folder. A package or disc image must not be inside it either. The same rules apply to the output folder.
7. Game source and executable are optional, so a project can be saved early. The dashboard then shows a warning and a "Choose" button.
8. If creation fails halfway, remove only the files created in that attempt.

**Import:** choose a folder with exactly one `*_manifest.toml`, or pick one if there are several. Read `name`, `sdk_version` and `game_root` from `[project]`, and `file_path` from `[entrypoint]`. Paths are relative to the manifest. The reader supports quoted strings in those two tables. If a value uses another form, report the line and ask the user to fill it in. Never write to the imported folder. A disc image or package as `game_root` is accepted and shown as such, with no XEX checksum.

### 2.7 Screens

| Section | Phase 1 behaviour |
|---|---|
| Dashboard | Active project, game source and kind, executable status and checksum, warnings and recent events, all real. The other statistics say "Not available yet" and name the phase that adds them. Build history says "No builds recorded" |
| Projects | Searchable table with name, folder, executable status and last opened. New, Import, Open existing, Edit, Make active, Show in Finder, Remove from list |
| Game Analyzer, Recompiler, Compatibility, Runtime, PS5 Builder | `NotBuiltYetView`: what the section will do and its phase. No buttons |
| Logs | App log with level filter, search, copy, and Show log file in Finder. Follows new lines unless the user scrolls up |
| Settings | Appearance (system, light, dark), default projects folder, log level |

Also required: menu commands for New Project (Cmd N) and Open (Cmd O), VoiceOver labels on icon buttons, and correct layout at 900 by 600 points.

The PS5 Builder page must say that no PS5 backend exists.

### 2.8 Logging

- `AppLogger` writes to the system log, a daily file in `~/Library/Logs/RecompStudio/`, and an in-memory list of the latest 5,000 entries for the Logs page.
- Levels are debug, info, warning and error. Keep 14 daily files.
- Log every project change and failure. Do not log file contents.

### 2.9 Tests

Core tests, run with `swift test`:

- Database: fresh creation, reopening, a refused newer version, rollback after a failed write.
- Project store: create, save, close and reopen gives the same values; two projects never share data; unusual characters in names; a library rebuilt from an existing project.
- Path validation: nested folders both ways, symbolic links, a non-empty folder, a missing folder.
- Name suggestion: names with and without " - "; a name starting with a digit; a name with no Latin letters gives an empty field to fill in.
- Fingerprint: known data gives the known SHA-256; cancelling stops it.
- Game source detection: folder, each package type, a disc image at each position, and an unknown file.
- Executable check: XEX2, XEX1, XBE, other bytes, empty file. Use a made-up small file, never game data.
- Manifest reader: the sample in A2.2, comments, an unsupported form, a missing key, several manifests.
- Original files: byte count, checksum and modification date of a sample game folder are the same after create, import, edit and remove.

One UI test creates a project, quits, reopens the app and finds the project.

### 2.10 Phase 1 is complete when

1. `swift test` passes, and `xcodebuild` builds the app with no errors and no new warnings. Save the exact commands and output.
2. A user can create a project for any game, quit, reopen and see the same details. "N3 - Ninety-Nine Nights" is the first one to try.
3. A second project for a different game keeps separate data, and projects can use a folder, a package or a disc image.
4. An existing ReXGlue project can be imported and its folder is unchanged.
5. Choosing a file that is not an XEX gives a clear message.
6. Choosing a very large file does not freeze the window.
7. Light and dark appearance both look right.
8. Every visible button does what it says.
9. No statistic appears that was not measured.
10. `README.md` explains what works and what is not built yet, `docs/building.md` how to build, and `docs/dependencies.md` lists dependencies.

### 2.11 Suggested build order

1. Package, app target, sidebar, `NotBuiltYetView`. The app runs.
2. SQLite wrapper, migrations and tests.
3. Path validator, fingerprint, manifest reader and tests.
4. Project store and tests.
5. Projects section with create, import, edit and remove.
6. Dashboard, Logs and Settings.
7. UI test, README and the acceptance list above.

### 2.12 Disc image positions

ReXGlue 0.15.0 looks for the text 0x10000 bytes after each of these start positions: `0x0`, `0xFB20`, `0x20600`, `0x2080000` and `0xFD90000` (from `src/filesystem/gdfx.cpp`). Read only those bytes, never the whole image.

## 3. Phase 2: ReXGlue integration

**Start only after** Phase 1 is accepted and Mac checks 4 to 6 (A12) have results. Checks 1 to 3 passed on 23 December 2026.

| Milestone | Done when |
|---|---|
| 2.1 Process runner | Output streams live, cancelling stops child processes, a missing tool gives a clear message |
| 2.2 Tool and SDK detection | Finds CMake, Ninja, Git, Xcode and SDK versions, or says what is missing |
| 2.3 SDK setup | Downloads the pinned package after approval, checks its SHA-256, and records version and commit. Source build is the second option |
| 2.4 Project generation | `rexglue init` runs in the project and the manifest references the game source |
| 2.5 Codegen | A synthetic good file succeeds, a synthetic bad file shows its unresolved call. Phases and elapsed time are real |
| 2.6 Build | CMake configure and build run with chosen preset, SDK path, job limit, log and history. Success comes from the exit code, not the step count |
| 2.7 Real game codegen | A real executable runs through codegen, starting with N3. The result is recorded even if it fails |
| 2.8 Other sources | Codegen from a package and from a disc image works, or the failure is documented |

**Finished on 23 December 2026.** Results are in `phase-2-results.md`.

The parsers get their first test samples from the real outputs in A2.1. `tools/make_synthetic_xex.py` in the project files generates the synthetic XEX (`make_synthetic_xex.py <output> good` or `bad`), so that no game data enters the repository.

## 4. Phase 3: analysis and compatibility

| Milestone | Done when |
|---|---|
| 3.1 Function import | Functions from the generated map, partition file and log appear in SQLite, and the count matches codegen's |
| 3.2 `xexinfo` helper | JSON lists sections, imports by library and ordinal, and exports. It works on the synthetic file and two unrelated games |
| 3.3 Function table | About 14,000 rows scroll, filter and search smoothly. If the SwiftUI table is too slow, use an AppKit table |
| 3.4 Status rules | Each rule in A6.8 has tests. Compiled never changes to Tested without evidence |
| 3.5 Compatibility | Twelve categories with sources, notes and tests |
| 3.6 Hooks | Create a hook from a correct template, link it to its function, and rebuild without losing it |
| 3.7 Variants and DLLs | A project can hold several releases and extra modules without mixing addresses |
| 3.8 Game profiles | A profile exports, imports, and applies only to an exact match after the user approves. N3's public hints become the first one |
| 3.9 Second game | An unrelated game goes through 2.7 to 3.6 with no app code changes made for it alone |
| 3.10 Reports | Missing-function and analysis reports export to Markdown and CSV |

## 5. Getting a game running on the Mac

This track starts after Phase 2 and can run beside Phase 3. The steps are the same for every game, and the app records how far each project got. Each step has a stop point, where we record what blocks it before spending more time.

| Step | Success | If it fails |
|---|---|---|
| G1 Codegen | No validation errors, with hints where needed | Record each unresolved address |
| G2 Compile and link | A Mac executable is linked | Record errors, time and memory |
| G3 Boot with the null driver | Reaches the game's main loop | First missing import or crash becomes a compatibility item |
| G4 Picture on MoltenVK | Title or attract sequence appears | Try the SDK's fallback settings, then decide whether to continue |
| G5 Playable test | A chosen level, sound, controller and save | List defects by category |

**N3 passed G3 on 23 December 2026**, with no fix needed. Results are in `g3-boot-results.md`. **It passed G4 the same day**, see `g4-picture-results.md`. G5 has started: a mission was finished and saving worked, with lag in big battles, see `n3-lag-results.md`.

**N3 goes first.** Its Windows version is the best reference when Mac behaviour looks wrong, although its authors have not validated the full game. The second game is still to be chosen. A smaller, simpler game would tell us more at lower cost than another large one.

## 6. Phase 4: PS5 research and design

| Milestone | Done when |
|---|---|
| 4.1 Difference report | **Done 24 December 2026:** `ps5-differences.md`. Every PS5 change in the reference is listed by area, file, purpose and licence |
| 4.2 Static program prototype | **Done 24 December 2026: they can.** A test on Linux shows whether ReXGlue 0.15.0 modules can be linked into one program |
| 4.3 Interface design | **Done 24 December 2026:** `ps5-interfaces.md`. Each area in A7 has an interface or a named SDK change |
| 4.4 Toolchain check | **Done 23 December 2026: it works.** The x86-64 Linux system is tried on the Mac, with time and memory recorded in `phase-4-results.md` |
| 4.5 Base decision | **Done 24 December 2026: option A.** Choose option A or B from A5.5, using results from 4.2 |
| 4.6 App report | **Done 23 December 2026.** The PS5 page shows the real status of every area |

**Stop point:** if 4.2 fails and option B is not acceptable, Phase 5 does not start. 4.2 passed, so this stop point is cleared.

## 7. Phase 5: experimental PS5 work

**Decisions needed first**

1. **Decided 23 December 2026: yes.** Fake-signed output is allowed for a jailbroken test console. It replaces the rule in A5.3 for this use only.
2. **Decided 23 December 2026: yes.** The PS5 code gets its own GPL-3.0 project, a folder on the Mac for now. The app may be shared on GitHub later.
3. **Decided 23 December 2026:** a jailbroken PS5 on system version 13.60.

| Milestone | Done when |
|---|---|
| 5.1 Toolchain detection | **Done 23 December 2026** (`phase-5-results.md`). The app shows what is present and missing |
| 5.2 Small test program | **Done 23 December 2026** on system 13.60. Written from scratch, shows a colour, plays a tone and reads the controller on real hardware |
| 5.3 Memory, threads and files | **Done 23 December 2026.** Test programs pass on hardware |
| 5.4 ReXGlue synthetic game | **Done 23 December 2026**, build `f0caba77`, 20 of 20 checks. The synthetic executable runs on hardware |
| 5.5 First real game on PS5 | Attempted only with a game that has passed G5 on the Mac. Preparation started: the graphics driver passed on the console on 24 December 2026, and ReXGlue showed a program's painted picture through it on the console the same day. Drawing with Xbox 360 shaders passed there too, 29 of 29. Sound, controller and large files passed as well, 33 of 33. N3 runs on the PS5: first mission finished and the save loaded after a restart (`5665f244`, 24 December 2026). `47890869` fixes the memory of the game's threads and played well for 28 minutes. A `.pkg` of the test program installed and passed 33 of 33 on 13.60. **Done 24 December 2026:** the N3 `.pkg` was installed, played, saved and loaded its save on the console |
| 5.6 PS5 package from the app | Built 24 December 2026, see `phase-5-results.md`. The PS5 Builder page unpacks a game, builds the PS5 program and makes the `.pkg`, for any project with one `default.xex` |
| 5.7 Setup from the app | Built 24 December 2026. One button downloads and builds all PS5 tools (`ps5-setup.md`) |

Nothing is marked "tested on hardware" without a recorded test.

## 8. Decisions

| Decision | Recommended | When |
|---|---|---|
| Prebuilt SDK or source build | Prebuilt first. It already runs on the Mac | Before Phase 2 |
| N3 approach | New project on 0.15.0 using N3's BSD hints as a profile | Phase 2 |
| Second test game | One small, unrelated game | Before milestone 3.9 |
| Git repository for the app | Private GitHub repository | Done 24 December 2026 |
| PS5 base | **Decided: option A**, ReXGlue 0.15.0 | Phase 4 |
| Fake-signed output | A project decision | Before Phase 5 |

**Phase 1 needs none of these answers and can start now.**
