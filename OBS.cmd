@echo off
setlocal
cd /d "%~dp0"
if exist "demo-app\appsettings.Local.json" goto launch
echo OBS v3 - Ilk kurulum. Mevcut TranscriptDB korunur.
echo Yerel demo hesaplari icin bir parola belirleyin. Kurulum birkac dakika surebilir.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\setup.ps1" -PrivateDemo
if errorlevel 1 goto failed
:launch
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\start.ps1" -PrivateDemo
if not errorlevel 1 exit /b 0
:failed
echo Kurulum veya baslatma basarisiz. Son hata ve logs klasorunu kontrol edin.
if not defined TDB_NO_PAUSE pause
exit /b 1
