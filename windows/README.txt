The Windows app of XRecomp360

native/README.txt is the read-me for users: what the app needs, how to install, update and remove it.

app      what the app does (engine, in Python) and shows (web)
native   what makes the installer: the window XRecomp360.exe, the translator and the parts for the PS5, all without Linux
         build_tools.sh, make_parts.sh, package.sh and release.sh each say at their top what they need and make
tests    takes made-up games through the whole engine

The version and build number are those of the Mac app, in the Xcode project.
app/linux, app/launcher.ps1, XRecomp360.cmd, Uninstall.cmd and package.sh belong to an earlier version that used WSL. It is not released.
