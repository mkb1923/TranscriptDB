@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\roles.ps1" %*
set "rc=%ERRORLEVEL%"
if not defined TDB_NO_PAUSE pause
exit /b %rc%
