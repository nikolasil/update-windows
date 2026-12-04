@echo off
rem Double-click this to change the settings in a window. Changes are saved to settings.local.psd1
rem (this PC only); settings.psd1 keeps the defaults.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Settings
