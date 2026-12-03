@echo off
rem Double-click this to run update.ps1 (bypasses the execution policy for this run only).
rem Options are passed through, e.g.:  update.cmd -Only winget,pip   update.cmd -Skip "Disk cleanup"   update.cmd -List
rem   update.cmd -History (open the history of past runs)   update.cmd -Unattended (never wait for Enter)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" %*
