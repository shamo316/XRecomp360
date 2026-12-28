XRecomp360 for Windows, test version without Linux

It turns an Xbox 360 game that you own into a .pkg for a PS5 that was opened for homebrew.

WHAT YOU NEED
- Windows 11, 64 bit, with an Intel or AMD processor
- 16 GB of memory or more
- About 40 GB of free space on drive C: for a game of one disc. Most of it is free again after the .pkg is made.
- An internet connection for the setup (about 115 MB)
It needs no WSL, no virtualization and no restart.

START
1. Unpack the whole zip file into a folder that OneDrive does not upload, for example Downloads.
2. Open XRecomp360.cmd. If Windows says that it protected your PC, choose "More info" and "Run anyway". The app is not signed.
3. In the window, open Setup and choose Set Up. This takes a few minutes, once.
4. Open Make .pkg, choose a game and press Start.
Finished .pkg files are in Documents\XRecomp360. If OneDrive holds your Documents, they are in a folder XRecomp360 next to it, so that they are not uploaded. Setup shows the folder.

Keep the black window open while it works.

IF SOMETHING GOES WRONG
Open Logs and choose Save Problem Report, then send that file. It has no file of a game, and no Windows user name.
If the window does not open at all, send this file: %LOCALAPPDATA%\XRecomp360\launcher.log

REMOVE
Open Uninstall.cmd, then delete this folder.

XRecomp360 is free software under the GNU GPL version 3 or later. See LICENSE.txt and SOURCES.txt.
It is not made or approved by Microsoft or Sony. Use it only with copies of games that you own.
