XRecomp360 for Windows


It turns an Xbox 360 game that you own into a .pkg for a PS5 that was opened for homebrew.

WHAT YOU NEED
- Windows 11, 64 bit, with an Intel or AMD processor
- 16 GB of memory or more
- About 40 GB of free space on drive C: for a game of one disc. Most of it is free again after the .pkg is made.
- An internet connection for the setup (about 115 MB)
It needs no WSL, no virtualization and no restart.

START
1. Open XRecomp360-v<version>-Win.exe. If Windows says that it protected your PC, choose "More info" and "Run anyway". The app is not signed by a company.
2. It installs only for you and asks for no administrator. XRecomp360 is then in the Start menu.
3. In XRecomp360, open Settings and choose Set Up. This takes a few minutes, once.
4. Open Make .pkg, choose a game and press Start.
Add-ons (DLC) that you own can go into the .pkg of their game. Choose the files, or the folder with them, on the row of the game before you press Start.

DualSense triggers and rumble: in every game, hold L1 + R1 and press the touchpad to set them. The triggers are off at first.
Sharper picture, smoother edges and frame generation: hold L1 + R1, press the touchpad, and choose Picture with R1.

Finished .pkg files are in Documents\XRecomp360. If OneDrive holds your Documents, they are in a folder XRecomp360 next to it, so that they are not uploaded. Settings shows the folder.

Finished games also leave files that only help to make the .pkg again faster. Clean Up on the Settings page removes them. The .pkg files stay.

GAME UPDATES
A game whose .pkg was made with v0.6.1 or later can take small updates, without a new .pkg. On the page Game Updates, change the switches if you like, and choose Make Update.
Send to PS5 brings it to an FTP program that runs on your PS5, for example NASPkg. Type the address of the PS5 on the Settings page first. You can also copy the folder yourself.
An update is for your own PS5 and fits only the .pkg that was made on the same PC. XRecomp360 sends it only to the address that you typed.

UPDATES OF XRECOMP360
XRecomp360 looks for a new version when it opens and asks before it installs one. Your tools, projects and settings stay.
It only takes updates that the maker of XRecomp360 signed. Settings has a switch to turn this off.

IF SOMETHING GOES WRONG
Open Logs and choose Save Problem Report, then send that file. It has no file of a game, and no Windows user name.
If the window does not open at all, send this file: %LOCALAPPDATA%\XRecomp360\work\logs\server.log

REMOVE
Windows Settings, Apps, Installed apps, XRecomp360, Uninstall. It asks whether your tools and projects should go too. Finished .pkg files stay.

XRecomp360 is free software under the GNU GPL version 3 or later. See LICENSE.txt and SOURCES.txt.
It is not made or approved by Microsoft or Sony. Use it only with copies of games that you own.
