@echo off
setlocal
cd /d "%~dp0"
call "%~dp0Dogrula.cmd" -Rehearse %*
exit /b %ERRORLEVEL%
