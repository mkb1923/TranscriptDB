@echo off
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\verify.ps1" %*
set "rc=%ERRORLEVEL%"
if not defined TDB_NO_PAUSE pause
exit /b %rc%
