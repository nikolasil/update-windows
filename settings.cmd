@echo off
rem Double-click this to change the settings in a window. Changes are saved to settings.local.psd1
rem (this PC only); settings.psd1 keeps the defaults.
if exist "%~dp0Update Windows.exe" (start "" "%~dp0Update Windows.exe" -Settings) else (start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Settings)
