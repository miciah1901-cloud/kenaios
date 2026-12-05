@echo off
rem Kenai OS: put this folder on GitHub (repo: kenaios) and start the build
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-github.ps1"
echo.
pause
