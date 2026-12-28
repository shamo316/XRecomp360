# Updates

From version 0.3.0 on, the app can update itself. [Sparkle](https://sparkle-project.org) looks for a new version, checks it, replaces the app and opens it again. The app shows its own banner instead of Sparkle's windows.

## What the app does

- It reads `appcast.xml` of the latest GitHub release of this repository when it opens (`SUFeedURL` in `RecompStudio/Info.plist`), and once a day while it is open. That works only while the repository is public. When the list cannot be read, the app says nothing, unless the check was asked for.
- **Update and Restart** downloads the disk image, checks it and restarts. When a tool runs or a window waits for input, the restart waits until that is done.
- Projects, settings and the PS5 tools are outside the app and stay as they are.
- An app that runs from the disk image cannot replace itself. It asks to be moved to Applications.

## The signature

The app has no Apple signature. So the list and each disk image are signed with a key of this project (Ed25519). `SUPublicEDKey` in `RecompStudio/Info.plist` is the public half. The app refuses a list or disk image that was changed or signed with another key.

The private half is only in the Keychain of the release Mac, under the account `XRecomp360`. It never belongs in the repository, the app or a log. **Without it, no copy of the app that is out there can be updated any more**, so it needs a backup.

Sparkle is signed by other people than the app. macOS then refuses to load it, so the app has the entitlement `com.apple.security.cs.disable-library-validation`. It can go once the app has an Apple signature.

## Making a release

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`. Sparkle compares the second one.
2. Write what is new to `releases/v<version>-notes.md`. The banner shows it under What's New. Only what changed since the version before, because the earlier releases keep their own notes.
3. Run `tools/release.sh`. With `PS5_TOOLS=<folder>` it also lets the new app make a checked `.pkg` of a made-up game, on a copy of PS5 tools that the app has set up in that folder. `tools/check-version.sh <XRecomp360.app> <folder>` does only that, in about a minute. The first time, macOS asks whether `generate_appcast` may use the key.
4. For Windows, make the installer with `windows/native/package.sh` from the same commit, and its signed list with `windows/native/release.sh`.
5. Make the GitHub release with the tag `v<version>`, spelled as in `appcast.xml`. Add the disk image, `appcast.xml`, the installer, `XRecomp360-Windows.json` and `XRecomp360-Windows.json.sig`. A latest release without `appcast.xml` stops all updates of the Mac app until it is added. A release for only one system carries the lists of the other one along unchanged.

## Tested

On 2026-12-24 on macOS 27.3, with two made-up versions, a test key and a server on the same Mac:

- 0.3.0 found 0.3.1, installed it and opened it again.
- A changed disk image, a changed list, a list signed with another key and a missing list were refused, and 0.3.0 stayed.
- With an open file panel, the restart waited until it was closed.

On 2026-12-27 an installed app found version 0.5.5 on GitHub and updated itself to it.

Not checked on their own: a second Mac, a copy that a browser downloaded, and a full disk.
