@echo off
setlocal
title Automatoes Simulator T3 setup
node "%~dp0tools\t3-setup.mjs" --apply
set "result=%ERRORLEVEL%"
echo.
pause
exit /b %result%
