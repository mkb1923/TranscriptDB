@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\setup.ps1" %*
if errorlevel 1 (echo. & echo Kurulum tamamlanamadi. Ayrintilar icin logs klasorune bakin.) else (echo. & echo Kurulum tamamlandi. Baslat.cmd ile acabilirsiniz.)
pause
