# Read-only academic checks against the local, already running OBS demo.
param([ValidateRange(5080,5099)][int]$Port=5080,[switch]$PublicOnly)
$ErrorActionPreference='Stop'
Set-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
$instancePath = Join-Path (Get-Location) 'demo-app\active-instance.json'
if (!$PSBoundParameters.ContainsKey('Port') -and (Test-Path -LiteralPath $instancePath)) {
    $instance = Get-Content -LiteralPath $instancePath -Raw | ConvertFrom-Json
    $server = Get-Process -Id ([int]$instance.processId) -ErrorAction SilentlyContinue
    if (!$server -or $server.ProcessName -ne 'dotnet' -or
        $server.StartTime.ToUniversalTime().Ticks.ToString() -ne $instance.started) {
        throw 'Son demo kapali. OBS.cmd ile yeniden acin veya Roller.cmd -Port 5081 gibi acik demonun portunu belirtin.'
    }
    $Port = [int]$instance.port
}
$base="http://localhost:$Port"
if (!(Test-Path 'tests/node_modules/playwright-core/package.json')) {
    Push-Location tests
    try {
        & npm.cmd ci --ignore-scripts --no-audit --no-fund
        if ($LASTEXITCODE) { throw 'Playwright kurulumu basarisiz.' }
    } finally { Pop-Location }
}
if ($PublicOnly) { & node.exe tests/roles-live.mjs $base --public; exit $LASTEXITCODE }
try {
    $r=Invoke-WebRequest -UseBasicParsing -Uri "$base/Account/Login" -MaximumRedirection 0 -TimeoutSec 6
    if (!$r.Content.Contains('nova.13')) { throw 'Demo bulunamadi.' }
} catch { throw "OBS.cmd ile demoyu acin. Farkli bir port kullaniyorsaniz Roller.cmd -Port 5081 seklinde calistirin. Hedef: $base" }
Write-Host "OBS rol testleri - $base"
Write-Host 'Ortak demo parolasini bir kez yazin. Parola kaydedilmez. Ders, not ve kayitlar degismez.'
$secret=Read-Host 'Demo parolasi' -AsSecureString
if (!$secret.Length) { throw 'Parola bos.' }
$start=New-Object System.Diagnostics.ProcessStartInfo
$start.FileName=(Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
$start.WorkingDirectory=(Get-Location).Path
$start.Arguments="tests/roles-live.mjs $base"
$start.UseShellExecute=$false
$start.RedirectStandardInput=$true
$child=[Diagnostics.Process]::Start($start)
try {
    $ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    try {
        $bytes=[Text.Encoding]::UTF8.GetBytes([Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr))
        $child.StandardInput.BaseStream.Write($bytes,0,$bytes.Length)
        $child.StandardInput.BaseStream.WriteByte(10)
    } finally {
        if ($bytes) { [Array]::Clear($bytes,0,$bytes.Length) }
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
        $secret.Dispose()
        $child.StandardInput.Close()
    }
    $child.WaitForExit()
    $rc=$child.ExitCode
} finally { $child.Dispose() }
Write-Host 'Sonuc: logs\roles-*.txt'
exit $rc
