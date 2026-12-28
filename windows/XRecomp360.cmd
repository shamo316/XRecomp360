@echo off
rem Starts XRecomp360. Everything is in app\launcher.ps1. This only lets Windows run that one file, for this start.
title XRecomp360
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\launcher.ps1" %*
if errorlevel 1 pause
