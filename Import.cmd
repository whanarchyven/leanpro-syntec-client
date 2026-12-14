@echo off
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-Fleet.ps1" -Transfer Import
exit /b %errorlevel%
