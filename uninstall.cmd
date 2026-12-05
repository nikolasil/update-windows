@echo off
rem Double-click this to remove what Update Windows set up on this PC: the scheduled runs, shortcuts,
rem the tray icon, the Go back links and the Event Log source. Lists them and asks first; asks for admin
rem rights once. Then delete this folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Uninstall
