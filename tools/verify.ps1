# Reproduce Ticket 01 without running setup against a working database.
[CmdletBinding()]
param([string]$Server='(localdb)\MSSQLLocalDB',[switch]$Offline,[switch]$Rehearse)
if ($Offline -and $Rehearse) { throw 'Rehearsal requires SQL Server and a browser.' }
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
$dir=Join-Path $root 'logs'
[void][IO.Directory]::CreateDirectory($dir)
$log=Join-Path $dir ('baseline-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.txt')
$failed=@()
function Invoke-BaselineStage([string]$Title,[string]$Command,[string[]]$Parameters) {
    Write-Host "== $Title" -ForegroundColor Cyan
    if (Get-Command $Command -ErrorAction SilentlyContinue) {
        $lines = & $Command @Parameters 2>&1
        $code = $LASTEXITCODE
    } else {
        $lines = "Missing command: $Command"
        $code = 1
    }
    $lines | Out-String | Add-Content -LiteralPath $log -Encoding utf8
    $lines | Select-Object -Last 5 | ForEach-Object { Write-Host "$_" }
    $state = if ($code) { $script:failed += $Title; 'INCOMPLETE' } else { 'PASS' }
    $msg = "$Title $state (exit $code)"
    Add-Content -LiteralPath $log -Value $msg -Encoding utf8
    Write-Host $msg
}
$invoke = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File')
Write-Host "Log: $log"
# Native command errors are recorded by exit code, including Windows PowerShell stderr.
$ErrorActionPreference='Continue'
Invoke-BaselineStage 'Offline' 'powershell.exe' ($invoke + @('tests\validate-baseline.ps1'))
if (!$Offline) {
    Invoke-BaselineStage 'SQL' 'powershell.exe' ($invoke + @('tools\run_tests.ps1','-Server',$Server,'-SqlOnly'))
    Invoke-BaselineStage 'Web build' 'dotnet.exe' @('build','TranscriptWeb/TranscriptWeb.csproj','--configuration','Release','--nologo')
    if ($failed -notcontains 'Web build') {
        Invoke-BaselineStage 'Render' 'dotnet.exe' @('run','--project','tests/Render','--configuration','Release')
    }
    if (!(Test-Path -LiteralPath 'tests/node_modules/playwright-core/package.json')) {
        if (Get-Command npm.cmd -ErrorAction SilentlyContinue) {
            Invoke-BaselineStage 'Browser package' 'npm.cmd' @('install','--prefix','tests','--ignore-scripts','--no-audit','--no-fund','--fetch-retries=1')
        } else { $failed += 'Node and npm' }
    }
    if ($failed -notcontains 'SQL' -and $failed -notcontains 'Web build' -and (Test-Path 'tests/node_modules/playwright-core/package.json')) {
        Invoke-BaselineStage 'Browser' 'powershell.exe' ($invoke + @('tools\role-smoke.ps1','-Server',$Server))
        if ($Rehearse -and !$failed.Count) {
            Invoke-BaselineStage 'Rehearsal' 'powershell.exe' ($invoke + @('tools\rehearse.ps1','-Server',$Server))
        }
    } else {
        $failed += 'Browser not run'
    }
}
if ($failed.Count) {
    $msg = 'INCOMPLETE: ' + ($failed -join ', ')
    Add-Content -LiteralPath $log -Value $msg -Encoding utf8
    Write-Host $msg -ForegroundColor Yellow
    exit 1
}
if ($Offline) { Write-Host 'Offline checks only. No database or browser tested.' }
else { Write-Host 'All baseline stages passed.' -ForegroundColor Green }
