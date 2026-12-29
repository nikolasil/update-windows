@echo off
rem Double-click this for the main window: everything in one place.
if exist "%~dp0Update Windows.exe" (start "" "%~dp0Update Windows.exe") else (start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Window Dashboard)
