@echo off
rem Double-click this to stop the scheduled update runs (enable-schedule.cmd switches them on again).
rem Asks for admin rights once.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Unschedule
