@echo off
rem Double-click this for a window with everything: update, check, reports, the steps, settings,
rem the scheduled runs, the desktop shortcut and the tray icon. Asks for admin rights once.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Menu
