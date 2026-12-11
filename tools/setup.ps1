<#
.SYNOPSIS
  TranscriptDB v2 - one-click Windows setup (called by Kurulum.cmd).

.DESCRIPTION
  1. Checks .NET 8 SDK and sqlcmd (offers winget installation when missing).
  2. Finds a SQL Server instance (localhost, .\SQLEXPRESS, (localdb)\MSSQLLocalDB or -Server).
  3. Database:
       - TranscriptDB does not exist  -> fresh install: 00..07, 08b, 10, 11, 12 (demo data, unless -NoDemo), app user.
       - TranscriptDB exists          -> SAFE UPGRADE: COPY_ONLY backup, then only the idempotent v2 scripts (10, 11).
                                         No table is dropped and no row is deleted.
       - -Rebuild                     -> deletes and recreates the database, ONLY after a backup and after the user types SIL.
  4. Publishes the web app to .\app and writes app\appsettings.Local.json (server name, demo flag).
  5. Demo accounts get a password you choose (only accounts that still have the demo placeholder).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\setup.ps1
  powershell -ExecutionPolicy Bypass -File tools\setup.ps1 -Server ".\SQLEXPRESS"
  powershell -ExecutionPolicy Bypass -File tools\setup.ps1 -NoDemo
#>
[CmdletBinding()]
param(
    [string]$Server,
    [string]$SqlUser,
    [switch]$NoDemo,
    [switch]$Rebuild
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $Root
$Db = "TranscriptDB"
$LogDir = Join-Path $Root ("logs\setup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

function Say([string]$text, [string]$color = "Gray") { Write-Host $text -ForegroundColor $color }
function Step([string]$text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Cyan }
function Fail([string]$text) { Write-Host ""; Write-Host "HATA: $text" -ForegroundColor Red; exit 1 }
function Ask-YesNo([string]$question) {
    $a = Read-Host "$question [E/H]"
    return $a -match '^(e|evet|y|yes)$'
}
function Refresh-Path {
    $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
}
function Try-Winget([string]$id, [string]$label) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $false }
    if (-not (Ask-YesNo "$label bulunamadi. winget ile kurulsun mu?")) { return $false }
    winget install --id $id -e --accept-package-agreements --accept-source-agreements
    Refresh-Path
    return $true
}

Say ""
Say "  TranscriptDB v2 - Kurulum" "Yellow"
Say "  Mevcut veritabani izniniz olmadan silinmez; guncelleme oncesi yedek alinir." "DarkGray"

# ------------------------------------------------------------------ 1. prerequisites
Step "On kosullar"
function Has-DotNet8 {
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { return $false }
    return [bool]((dotnet --list-sdks 2>$null) | Where-Object { $_ -match '^8\.' })
}
if (-not (Has-DotNet8)) {
    [void](Try-Winget "Microsoft.DotNet.SDK.8" ".NET 8 SDK")
    if (-not (Has-DotNet8)) { Fail ".NET 8 SDK gerekli: https://dotnet.microsoft.com/download/dotnet/8.0 (kurduktan sonra Kurulum.cmd'yi yeniden calistirin)" }
}
Say "  .NET 8 SDK: tamam" "Green"
if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) {
    [void](Try-Winget "Microsoft.Sqlcmd" "sqlcmd")
    if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) { Fail "sqlcmd gerekli: https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility" }
}
Say "  sqlcmd: tamam" "Green"

# ------------------------------------------------------------------ 2. SQL Server
Step "SQL Server bulunuyor"
$auth = @("-E")
if ($SqlUser) {
    $sec = Read-Host "SQL kullanicisi '$SqlUser' icin parola" -AsSecureString
    $env:SQLCMDPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
    $auth = @("-U", $SqlUser)
}
function Sql([string]$query, [string]$database = "master") {
    $out = & sqlcmd -S $script:Server @auth -C -l 15 -d $database -h -1 -W -b -Q ("SET NOCOUNT ON; " + $query) 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($out | Out-String) }
    return (($out | Where-Object { "$_".Trim() -ne "" }) | Select-Object -First 1)
}
$candidates = if ($Server) { @($Server) } else { @("localhost", ".\SQLEXPRESS", "(localdb)\MSSQLLocalDB") }
$found = $null
foreach ($c in $candidates) {
    $script:Server = $c
    try { if ((Sql "SELECT 1") -eq "1") { $found = $c; break } } catch { }
}
if (-not $found) {
    Say "  SQL Server bulunamadi (denenen: $($candidates -join ', '))." "Yellow"
    if (Try-Winget "Microsoft.SQLServer.2022.Express" "SQL Server 2022 Express") {
        Fail "SQL Server kuruldu. Bilgisayari gerekirse yeniden baslatip Kurulum.cmd'yi tekrar calistirin."
    }
    Fail "SQL Server (Express/Developer/LocalDB) gerekli. Farkli bir sunucu icin: Kurulum.cmd -Server SUNUCU\ORNEK"
}
$Server = $found
$version = Sql "SELECT CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(50))"
Say "  Sunucu: $Server (SQL Server $version)" "Green"

# ------------------------------------------------------------------ 3. database
function Run-Script([string]$file) {
    $name = [IO.Path]::GetFileNameWithoutExtension(($file -replace "[\\/]", "_"))
    Say "  - $name"
    $log = Join-Path $LogDir "$name.log"
    & sqlcmd -S $Server @auth -C -I -b -f 65001 -i (Join-Path $Root $file) *> $log
    if ($LASTEXITCODE -ne 0) { Get-Content $log -Tail 25; Fail "$file calistirilamadi (ayrinti: $log)" }
}
function Backup-Db {
    $dir = Sql "SELECT CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(400))"
    if (-not $dir) { $dir = "C:\Temp" }
    $file = Join-Path $dir ("TranscriptDB_kurulum_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".bak")
    Say "  Yedek aliniyor: $file"
    [void](Sql "BACKUP DATABASE [$Db] TO DISK = N'$file' WITH COPY_ONLY, INIT, CHECKSUM")
    return $file
}
$base = @("00_create_database.sql", "01_schema.sql", "02_indexes.sql", "03_functions_views.sql", "04_procedures_core.sql",
          "04_procedures_grading.sql", "04_procedures_reports.sql", "05_triggers.sql", "06_security.sql", "07_seed_config.sql",
          "08b_audit_logging.sql", "10_v2_schema.sql", "11_v2_procedures.sql")

$exists = (Sql "SELECT CASE WHEN DB_ID(N'$Db') IS NULL THEN 0 ELSE 1 END") -eq "1"
$demo = $false
if ($exists -and $Rebuild) {
    Step "Veritabanini yeniden olusturma (-Rebuild)"
    Say "  DIKKAT: $Db SILINIP yeniden olusturulacak. Once tam yedek alinir." "Red"
    $confirm = Read-Host "  Devam etmek icin buyuk harflerle SIL yazin"
    if ($confirm -cne "SIL") { Fail "Onay verilmedi; veritabanina dokunulmadi." }
    $bak = Backup-Db
    Say "  Yedek: $bak" "Green"
    [void](Sql "ALTER DATABASE [$Db] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$Db];")
    $exists = $false
}
if (-not $exists) {
    Step "Yeni veritabani kuruluyor"
    foreach ($f in $base) { Run-Script $f }
    if (-not $NoDemo) { Run-Script "12_v2_demo_data.sql"; $demo = $true }
} else {
    Step "Mevcut veritabani guncelleniyor (veri korunur)"
    $schema = Sql "SELECT ISNULL((SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'schema_version'), N'1')" $Db
    Say "  Mevcut sema surumu: $schema"
    $bak = Backup-Db
    Say "  Yedek: $bak" "Green"
    if ((Sql "SELECT CASE WHEN OBJECT_ID(N'audit.Audit_Log') IS NULL THEN 0 ELSE 1 END" $Db) -eq "0") { Run-Script "08b_audit_logging.sql" }
    Run-Script "10_v2_schema.sql"
    Run-Script "11_v2_procedures.sql"
    $demo = (Sql "SELECT CASE WHEN EXISTS (SELECT 1 FROM dbo.Users WHERE username = 'ayse.yildiz') THEN 1 ELSE 0 END" $Db) -eq "1"
}
Run-Script "TranscriptWeb/Tools/create_app_user.sql"

# ------------------------------------------------------------------ 4. web application
Step "Web uygulamasi derleniyor"
$app = Join-Path $Root "app"
& dotnet publish (Join-Path $Root "TranscriptWeb/TranscriptWeb.csproj") -c Release -o $app --nologo -v q *> (Join-Path $LogDir "publish.log")
if ($LASTEXITCODE -ne 0) { Get-Content (Join-Path $LogDir "publish.log") -Tail 30; Fail "Derleme basarisiz (internet baglantisi NuGet paketleri icin gerekli)." }
$cs = "Server=$Server;Database=$Db;TrustServerCertificate=True;Application Name=TranscriptWeb;"
if ($SqlUser) { $cs += "User Id=$SqlUser;Password=$($env:SQLCMDPASSWORD);"; Say "  Not: SQL parolasi yalnizca app\appsettings.Local.json dosyasina yazildi." "Yellow" }
else { $cs += "Integrated Security=True;" }
$local = @{ ConnectionStrings = @{ TranscriptDb = $cs }; Demo = @{ ShowAccounts = $demo } } | ConvertTo-Json -Depth 4
Set-Content -Path (Join-Path $app "appsettings.Local.json") -Value $local -Encoding UTF8
Say "  Uygulama: $app" "Green"

# ------------------------------------------------------------------ 5. demo passwords
$placeholders = Sql "SELECT COUNT(*) FROM dbo.Users WHERE password_hash = CAST('PLACEHOLDER-set-with-usp_SetPasswordHash' AS VARBINARY(256))" $Db
if ([int]$placeholders -gt 0) {
    Step "Demo hesaplari icin parola"
    Say "  $placeholders hesapta henuz parola yok. Hepsi icin ayni demo parolasi atanacak (en az 8 karakter)."
    $s1 = $env:TDB_DEMO_PASSWORD   # unattended install: password may come from the environment
    while (-not $s1 -or $s1.Length -lt 8) {
        $p1 = Read-Host "  Demo parolasi" -AsSecureString
        $p2 = Read-Host "  Demo parolasi (tekrar)" -AsSecureString
        $s1 = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p1))
        $s2 = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p2))
        if ($s1.Length -ge 8 -and $s1 -ceq $s2) { break }
        Say "  Parolalar eslesmiyor veya 8 karakterden kisa." "Yellow"
        $s1 = $null
    }
    $env:TDB_DEMO_PASSWORD = $s1
    Push-Location $app
    & dotnet (Join-Path $app "TranscriptWeb.dll") seed-demo-passwords
    $code = $LASTEXITCODE
    Pop-Location
    Remove-Item Env:\TDB_DEMO_PASSWORD
    if ($code -ne 0) { Fail "Demo parolalari atanamadi." }
}

Step "Kurulum tamamlandi"
Say "  Baslatmak icin Baslat.cmd dosyasini cift tiklayin." "Green"
if ($demo) { Say "  Demo kullanicilari: admin, registrar, akara (ogretim uyesi), ayse.yildiz (ogrenci) ... (README.md)" }
Say "  Kayitlar: $LogDir" "DarkGray"
