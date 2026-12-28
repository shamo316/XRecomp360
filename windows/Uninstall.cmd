@echo off
rem Removes what XRecomp360 made on this PC, after a question.
title XRecomp360
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\launcher.ps1" -Uninstall
if errorlevel 1 pause
