@echo off
setlocal
if exist "%LOCALAPPDATA%\Roblox\mcp.bat" (
  call "%LOCALAPPDATA%\Roblox\mcp.bat" %*
  exit /b %ERRORLEVEL%
)
for /f "delims=" %%D in ('dir /b /ad /o-d "%LOCALAPPDATA%\Roblox\Versions" 2^>nul') do (
  if exist "%LOCALAPPDATA%\Roblox\Versions\%%D\StudioMCP.exe" (
    "%LOCALAPPDATA%\Roblox\Versions\%%D\StudioMCP.exe" %*
    exit /b %ERRORLEVEL%
  )
)
echo Roblox Studio StudioMCP.exe not found under %LOCALAPPDATA%\Roblox\Versions 1>&2
exit /b 1
