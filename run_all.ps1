<#
.SYNOPSIS
  Runs 00..09 in order against SQL Server with sqlcmd and stops at the first error.

.DESCRIPTION
  Windows counterpart of run_all.sh. NOT yet executed by the author - run it and read the output.
  - Windows authentication by default (-E); pass -SqlUser to use SQL authentication (password is prompted).
  - By default drops and recreates TranscriptDB (the tests change data and expect a fresh load).
  - sqlcmd switches: -I (QUOTED_IDENTIFIER ON, required by the filtered indexes), -b (exit code on error),
    -f 65001 (the files are UTF-8; 08_demo_data.sql contains Turkish characters), -C (trust the server
    certificate; needed by sqlcmd 18+ against a local instance with a self-signed certificate).
  - Output of every script is written to .\logs\<timestamp>\<script>.log
  - 09_tests.sql ends with a RAISERROR when any check fails, so a failing test run also stops this script.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\run_all.ps1   # if script execution is blocked
.EXAMPLE
  .\run_all.ps1                                   # localhost, Windows auth, clean rebuild
  .\run_all.ps1 -Server ".\SQLEXPRESS"            # named instance
  .\run_all.ps1 -Server localhost -SqlUser sa     # SQL auth, password is prompted
  .\run_all.ps1 -NoRebuild -From 09_tests         # re-run only the tests (only valid on a fresh 00..08b load)
#>
[CmdletBinding()]
param(
    [string]$Server = "localhost",
    [string]$SqlUser,
    [SecureString]$SqlPassword,
    [switch]$NoRebuild,
    [string]$From
)

$ErrorActionPreference = "Stop"
Set-Location -LiteralPath $PSScriptRoot

$scripts = @(
    "00_create_database", "01_schema", "02_indexes", "03_functions_views",
    "04_procedures_core", "04_procedures_grading", "04_procedures_reports",
    "05_triggers", "06_security", "07_seed_config", "08_demo_data", "08b_audit_logging", "09_tests"
)

if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) {
    Write-Error "sqlcmd was not found on PATH. Install the SQL Server command line utilities (sqlcmd) and open a new terminal."
}

# --- authentication arguments (the password is passed through the SQLCMDPASSWORD environment variable, not the command line)
$auth = @()
if ($SqlUser) {
    if (-not $SqlPassword) { $SqlPassword = Read-Host -AsSecureString "Password for $SqlUser" }
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SqlPassword)
    try { $env:SQLCMDPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    $auth = @("-U", $SqlUser)
} else {
    $auth = @("-E")
}
$common = @("-S", $Server) + $auth + @("-C", "-I", "-b", "-f", "65001")

$logDir = Join-Path $PSScriptRoot ("logs\" + (Get-Date -Format "yyyyMMdd_HHmmss"))
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

function Invoke-Sqlcmd-Checked([string[]]$extraArgs, [string]$label, [string]$logFile) {
    Write-Host ">>> $label" -ForegroundColor Cyan
    # Windows PowerShell 5.1 turns native stderr lines into errors; do not let "Stop" abort before the exit code is read
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try { & sqlcmd @common @extraArgs 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $logFile }
    finally { $code = $LASTEXITCODE; $ErrorActionPreference = $prev }
    if ($code -ne 0) {
        Write-Host "FAILED: $label (sqlcmd exit code $code). Log: $logFile" -ForegroundColor Red
        exit $code
    }
}

try {
    if (-not $NoRebuild) {
        # v2 safety: this developer script deletes TranscriptDB; ask first (the end-user installer is Kurulum.cmd and never drops data)
        Write-Host "run_all.ps1 TranscriptDB veritabanini SILER ve eski demo verisiyle yeniden kurar. Normal kurulum icin Kurulum.cmd kullanin." -ForegroundColor Yellow
        if ((Read-Host "Devam etmek icin SIL yazin") -cne "SIL") { throw "Cancelled: TranscriptDB was not touched." }
        $drop = "IF DB_ID(N'TranscriptDB') IS NOT NULL BEGIN ALTER DATABASE TranscriptDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE TranscriptDB; END"
        Invoke-Sqlcmd-Checked @("-Q", $drop) "drop TranscriptDB (clean rebuild)" (Join-Path $logDir "_drop.log")
    }

    $start = 0
    if ($From) {
        $start = [Array]::IndexOf($scripts, $From)
        if ($start -lt 0) { Write-Error "Unknown script name for -From: $From. Valid: $($scripts -join ', ')" }
    }

    for ($i = $start; $i -lt $scripts.Count; $i++) {
        $name = $scripts[$i]
        $file = Join-Path $PSScriptRoot "$name.sql"
        if (-not (Test-Path -LiteralPath $file)) { Write-Error "Missing file: $file" }
        $extra = @("-i", $file)
        if ($name -ne "00_create_database") { $extra = @("-d", "TranscriptDB") + $extra }
        Invoke-Sqlcmd-Checked $extra "$name.sql" (Join-Path $logDir "$name.log")
    }

    Write-Host "All scripts finished without a sqlcmd error. Read the PASS/FAIL table in $logDir\09_tests.log." -ForegroundColor Green
}
finally {
    Remove-Item Env:\SQLCMDPASSWORD -ErrorAction SilentlyContinue
}
