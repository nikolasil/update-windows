@echo off
rem Double-click this to run the updates by themselves on the days and time set in settings.psd1
rem (ScheduleDays / ScheduleTime, or settings.local.psd1). Run it again after changing them.
rem Asks for admin rights once. disable-schedule.cmd switches the scheduled runs off.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Schedule
