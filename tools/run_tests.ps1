<#
.SYNOPSIS
  Runs the database test suites on a throw-away copy named TranscriptDB_Test (TranscriptDB itself is never touched).
    1) original suite : 00..08 + 08b + 09_tests.sql (134 checks), then the v2 upgrade (10, 11) applied twice on top
    2) v2 suite       : 00..07 + 08b + 10 + 11 + 12 + create_app_user + 13_v2_tests.sql
  Then builds the web project. Usage:  Testler.cmd   or   tools\run_tests.ps1 -Server ".\SQLEXPRESS"
#>
[CmdletBinding()]
param([string]$Server = "localhost", [string]$SqlUser)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $Root
$Db = "TranscriptDB_Test"
$auth = @("-E")
if ($SqlUser) {
    $sec = Read-Host "SQL parolasi ($SqlUser)" -AsSecureString
    $env:SQLCMDPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
    $auth = @("-U", $SqlUser)
}
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("tdbtest-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
function Drop { & sqlcmd -S $Server @auth -C -b -Q "IF DB_ID('$Db') IS NOT NULL BEGIN ALTER DATABASE [$Db] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$Db]; END" | Out-Null }
function Run([string[]]$files) {
    foreach ($f in $files) {
        $text = [IO.File]::ReadAllText((Join-Path $Root $f), [Text.Encoding]::UTF8) -replace '\bTranscriptDB\b', $Db
        $copy = Join-Path $tmp ([IO.Path]::GetFileName($f))
        [IO.File]::WriteAllText($copy, $text, (New-Object Text.UTF8Encoding($false)))
        Write-Host ">>> $f"
        $out = & sqlcmd -S $Server @auth -C -I -b -f 65001 -i $copy 2>&1
        if ($LASTEXITCODE -ne 0) { $out | Select-Object -Last 40; Drop; throw "FAILED: $f" }
        $out | Where-Object { "$_" -match 'checks passed|FAIL' } | ForEach-Object { Write-Host "    $_" }
    }
}
$base = "00_create_database.sql", "01_schema.sql", "02_indexes.sql", "03_functions_views.sql", "04_procedures_core.sql", "04_procedures_grading.sql",
        "04_procedures_reports.sql", "05_triggers.sql", "06_security.sql", "07_seed_config.sql"
Write-Host "== Orijinal test paketi + v2 yukseltmesi" -ForegroundColor Cyan
Drop; Run ($base + "08_demo_data.sql", "08b_audit_logging.sql", "09_tests.sql", "10_v2_schema.sql", "11_v2_procedures.sql", "10_v2_schema.sql", "11_v2_procedures.sql", "tools/upgrade_checks.sql")
Write-Host "== v2 test paketi" -ForegroundColor Cyan
Drop; Run ($base + "08b_audit_logging.sql", "10_v2_schema.sql", "11_v2_procedures.sql", "12_v2_demo_data.sql", "TranscriptWeb/Tools/create_app_user.sql", "13_v2_tests.sql")
Drop
Remove-Item -Recurse -Force $tmp
Write-Host "== Web projesi derleniyor" -ForegroundColor Cyan
& dotnet build (Join-Path $Root "TranscriptWeb/TranscriptWeb.csproj") -nologo -v q
if ($LASTEXITCODE -ne 0) { throw "dotnet build failed" }
Write-Host "TUM TESTLER GECTI" -ForegroundColor Green
