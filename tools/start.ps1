<#
.SYNOPSIS
  TranscriptDB v2 - starts the web application (called by Baslat.cmd) and opens the browser.
#>
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $Root "app\TranscriptWeb.dll"
if (-not (Test-Path $app)) {
    Write-Host "Uygulama henuz kurulmamis. Once Kurulum.cmd dosyasini calistirin." -ForegroundColor Yellow
    Read-Host "Kapatmak icin Enter"; exit 1
}
# first free port from 5080
$port = 5080
while ($port -lt 5100) {
    $busy = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    if (-not $busy) { break }
    $port++
}
$url = "http://localhost:$port"
$env:ASPNETCORE_ENVIRONMENT = "Production"
$env:ASPNETCORE_URLS = $url
Write-Host ""
Write-Host "  TranscriptDB v2 calisiyor: $url" -ForegroundColor Green
Write-Host "  Durdurmak icin bu pencereyi kapatin veya Ctrl+C." -ForegroundColor DarkGray
Write-Host ""
$proc = Start-Process -FilePath "dotnet" -ArgumentList "`"$app`"" -WorkingDirectory (Split-Path $app) -NoNewWindow -PassThru
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Milliseconds 500
    try { Invoke-WebRequest -Uri "$url/Account/Login" -UseBasicParsing -TimeoutSec 2 | Out-Null; break } catch { }
    if ($proc.HasExited) { Write-Host "Uygulama baslatilamadi (veritabani baglantisini kontrol edin: Kurulum.cmd)." -ForegroundColor Red; Read-Host "Enter"; exit 1 }
}
Start-Process $url
Wait-Process -Id $proc.Id
