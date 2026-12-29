@echo off
rem Double-click this for the status icon by the clock: how the last run went, or that one is going
rem on. Click it for a small panel. The menu's This tool page can start it at sign-in.
if exist "%~dp0Update Windows.exe" (start "" "%~dp0Update Windows.exe" -Tray) else (start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Tray)
