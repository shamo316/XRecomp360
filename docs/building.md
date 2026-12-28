# Build the app from source

You need Xcode with Swift 6. It was built only with Xcode 27.3. Open `RecompStudio.xcodeproj` in Xcode and press Run, or build it in Terminal:

```bash
tools/build.sh Release
```

```bash
open "DerivedData/Build/Products/Release/XRecomp360.app"
```

An app that is still in the folder it was built in uses the PS5 tools in `ThirdParty`, when they are there. Other folders can be chosen on the **PS5 Builder** page, under Build Tools and PS5 Backend.

To make the disk image for a release from the committed code:

```bash
tools/release.sh
```

It builds in a neutral folder, stops when the app holds a name or path of this Mac, and writes `releases/XRecomp360-v<version>-MacOS.dmg` and `releases/appcast.xml`. It publishes nothing. A GitHub release with the tag `V<version>` needs both files, because the app finds updates through `appcast.xml` of the latest release. [How updates work](updates.md). The version is `MARKETING_VERSION` in the Xcode project. Each release also raises `CURRENT_PROJECT_VERSION`.

## Tests

```bash
swift test
```

```bash
tools/uitest.sh
```

The second one opens the app and controls the mouse and keyboard for about six minutes. Its files are made up and are deleted afterwards. Some core tests need ReXGlue in `ThirdParty` and are skipped without it. Results: [Phase 1](phase-1-results.md), [Phase 2](phase-2-results.md), [Phase 3](phase-3-results.md), [Phase 4](phase-4-results.md).

To take a game of your own from its image to a built program in a new folder, without starting it:

```bash
REAL_IMAGE="/path/to/game.iso" REAL_FOLDER=/tmp/new-folder swift test --filter RealImageTests
```

To go from a game of your own to a PS5 package in a new folder, with the real PS5 tools:

```bash
PS5_LIVE_GAME="/path/to/game.iso" PS5_LIVE_OUT=/tmp/new-folder swift test --filter PS5BuilderTests
```

To set up the PS5 tools in a new folder and make a package with them as on a Mac without developer tools, see [docs/ps5-setup.md](ps5-setup.md).
