@echo off
rem Removes the Linux system that XRecomp360 made, after a question.
title XRecomp360
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\launcher.ps1" -Uninstall
if errorlevel 1 pause
