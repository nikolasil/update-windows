@echo off
rem Double-click this for the status icon by the clock: green, yellow or red for how the last run
rem went (blue while one is going on), with a right-click menu. Menu option 9 starts it at sign-in.
start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Tray
