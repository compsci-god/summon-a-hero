@echo off
setlocal
title Automatoes Simulator setup
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\start.ps1"
set "result=%ERRORLEVEL%"
echo.
pause
exit /b %result%
