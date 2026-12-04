@echo off
rem Double-click this to run update.ps1 (bypasses the execution policy for this run only).
rem Options are passed through, e.g.:  update.cmd -Only winget,pip   update.cmd -Skip "Disk cleanup"   update.cmd -List
rem   update.cmd -Check (show what would update)   -History (past runs)   -Schedule / -Unschedule (scheduled runs; also enable-schedule.cmd / disable-schedule.cmd)
rem   update.cmd -Unattended (never wait for Enter)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" %*
