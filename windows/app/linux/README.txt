XRecomp360 for Windows, the version with WSL. It is not released: the version without Linux took its place.

It turns an Xbox 360 game that you own into a .pkg for a PS5 that was opened for homebrew.

WHAT YOU NEED
- Windows 11, 64 bit, with an Intel or AMD processor
- 16 GB of memory or more
- About 50 GB of free space on drive C: for a game of one disc. 15 GB of it are for the setup. Most of it is free again after the .pkg is made.
- An internet connection for the setup (about 2 GB)

START
1. Unpack the whole zip file into a folder that OneDrive does not upload, for example Downloads.
2. Open XRecomp360.cmd. If Windows says that it protected your PC, choose "More info" and "Run anyway". The app is not signed.
3. The first time it installs WSL, the Linux of Windows from Microsoft. Answer Y, then choose Yes when Windows asks for permission. Restart Windows (Restart, not Shut down) when the black window says so. Then open XRecomp360.cmd again.
4. In the window, open Setup and choose Set Up. This takes an hour or more, once. If it stops, choose Continue Setup.
5. Open Make .pkg, choose a game and press Start.
Finished .pkg files are in Documents\XRecomp360. If OneDrive holds your Documents, they are in a folder XRecomp360 next to it, so that they are not uploaded. Setup shows the folder.

Keep the black window open while it works.

IF SOMETHING GOES WRONG
Open Logs and choose Save Problem Report, then send that file. It has no file of a game, and no Windows user name.
If the window does not open at all, send this file: %LOCALAPPDATA%\XRecomp360\launcher.log

REMOVE
Open Uninstall.cmd, then delete this folder. WSL itself stays. If nothing else uses it, remove it in Settings, Apps.

XRecomp360 is free software under the GNU GPL version 3 or later. See LICENSE.txt.
It is not made or approved by Microsoft or Sony. Use it only with copies of games that you own.
