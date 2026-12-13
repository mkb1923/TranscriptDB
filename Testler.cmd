@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\run_tests.ps1" %*
set "rc=%ERRORLEVEL%"
if not "%rc%"=="0" echo Hata kodu: %rc%
if not defined TDB_NO_PAUSE pause
exit /b %rc%
