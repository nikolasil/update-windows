@echo off
rem Double-click this to update everything; a window shows how it goes.
rem With options it runs right here in the terminal, e.g.:  update.cmd -Only winget,pip   update.cmd -Skip "Disk cleanup"   update.cmd -List
rem   update.cmd -Check (show what would update)   -History (past runs)   -Schedule / -Unschedule (scheduled runs; also enable-schedule.cmd / disable-schedule.cmd)
rem   update.cmd -Unattended (never wait for Enter)
if not "%~1"=="" goto options
if exist "%~dp0Update Windows.exe" (start "" "%~dp0Update Windows.exe" -Window Run) else (start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Window Run)
exit /b
:options
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" %*
