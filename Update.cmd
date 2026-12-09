@echo off
setlocal
pushd "%~dp0" || exit /b 1
git pull --ff-only
if errorlevel 1 (
    popd
    pause
    exit /b 1
)
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-Fleet.ps1" -Update
set "RESULT=%ERRORLEVEL%"
popd
exit /b %RESULT%
