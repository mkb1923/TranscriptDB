[CmdletBinding()]
param([switch]$NoBrowser, [switch]$PrivateDemo, [Guid]$FixtureId = [Guid]::Empty, [scriptblock]$Probe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app\TranscriptWeb.dll'
if ($PrivateDemo) {
    $app = Join-Path $root 'demo-app\TranscriptWeb.dll'
    $env:ConnectionStrings__TranscriptDb=$null
    if (!(Test-Path (Join-Path $root 'demo-app\appsettings.Local.json'))) { throw 'Missing demo configuration.' }
}
if ($FixtureId -ne [Guid]::Empty) {
    $app = Join-Path $root ('logs\TranscriptDB_Test_' + $FixtureId.ToString('N') + '\app\TranscriptWeb.dll')
    if (!$Probe) { throw 'Missing test probe.' }
} elseif ($Probe) { throw 'Probes require a disposable installation.' }
if (!(Test-Path -LiteralPath $app)) { throw 'Uygulama henuz kurulmamis. Once Kurulum.cmd calistirin.' }
$ports = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port
$port = 5080..5099 | Where-Object { $_ -notin $ports } | Select-Object -First 1
if (!$port) { throw '5080-5099 arasinda bos port yok.' }
$url = "http://localhost:$port"
if ($Probe) { $url = "http://127.0.0.1:$port" }
$env:ASPNETCORE_ENVIRONMENT = 'Production'
$env:ASPNETCORE_URLS = $url
$process = Start-Process -FilePath 'dotnet' -ArgumentList ('"' + $app + '"') -WorkingDirectory (Split-Path $app) -WindowStyle Hidden -PassThru
try {
    $ready = $false
    for ($attempt = 0; $attempt -lt 60; $attempt++) {
        if ($process.HasExited) { throw "Uygulama baslatilamadi. Cikis kodu: $($process.ExitCode)" }
        try {
            $r = Invoke-WebRequest "$url/Account/Login" -UseBasicParsing -TimeoutSec 2
            if ($r.StatusCode -eq 200 -and $r.Content -match 'name="Username"' -and !$process.HasExited) {
                $ready = $true
                break
            }
        } catch { }
        Start-Sleep -Milliseconds 500
    }
    if (!$ready) { throw 'Giris sayfasi hazir degil. SQL Server ve uygulama ayarlarini kontrol edin.' }
    if ($PrivateDemo -and !$Probe) {
        # Point role checks at this installation, even if an older demo still owns 5080.
        $instance = [ordered]@{
            port = $port
            processId = $process.Id
            started = $process.StartTime.ToUniversalTime().Ticks.ToString()
        }
        $instance | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'demo-app\active-instance.json') -Encoding ASCII
    }
    Write-Host "TranscriptDB hazir: $url (Ctrl+C ile durdurun)" -ForegroundColor Green
    if ($Probe) { & $Probe $url; return }
    if (!$NoBrowser) { Start-Process $url }
    while (!$process.HasExited) { Start-Sleep -Milliseconds 500 }
    if ($process.ExitCode) { throw "Web process exited with code $($process.ExitCode)." }
} finally {
    if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
    $process.Dispose()
}
