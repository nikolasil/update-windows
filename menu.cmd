@echo off
rem Double-click this for a menu of everything: update, check, show the steps, reports, settings,
rem and turning the scheduled runs on or off. Asks for admin rights once.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Menu
