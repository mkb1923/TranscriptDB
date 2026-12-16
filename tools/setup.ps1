<#
.SYNOPSIS
  TranscriptDB v3 baseline - one-click Windows setup (called by Kurulum.cmd).

.DESCRIPTION
  1. Checks the .NET 8 target, restores and publishes before accessing SQL Server.
  2. Finds a SQL Server instance (localhost, .\SQLEXPRESS, (localdb)\MSSQLLocalDB or -Server).
  3. Database:
       - TranscriptDB does not exist  -> fresh install: 00..07, 08b, 10, 11, 12 (demo data, unless -NoDemo), app user.
       - TranscriptDB exists          -> SAFE UPGRADE: COPY_ONLY backup, then only the idempotent v2 scripts (10, 11).
                                         No table is dropped and no row is deleted.
       - -Rebuild                     -> deletes and recreates the database, ONLY after a backup and after the user types SIL.
  4. Writes app\appsettings.Local.json (server name, demo flag).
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
    [switch]$PrivateDemo,
    [switch]$Rebuild,
    [Guid]$FixtureId = [Guid]::Empty
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $Root
$Db = "TranscriptDB"
$isolated = $FixtureId -ne [Guid]::Empty
if ($isolated) {
    if (!$Server -or $Rebuild -or $SqlUser) { throw 'A rehearsal requires an explicit server and Windows authentication, without rebuild.' }
    $Db = 'TranscriptDB_Test_' + $FixtureId.ToString('N')
    $env:ConnectionStrings__TranscriptDb = $null
}
if ($PrivateDemo) {
    if ($isolated -or $NoDemo -or $Rebuild -or $SqlUser) { throw 'Separate demo requires Windows authentication and demo data.' }
    if (!$Server) { $Server='(localdb)\MSSQLLocalDB' }
    $Db='TranscriptDB_Demo_'+[Guid]::NewGuid().ToString('N')
    $env:ConnectionStrings__TranscriptDb=$null
}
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
Say "  TranscriptDB v3 - Kurulum" "Yellow"
Say "  Mevcut veritabani izniniz olmadan silinmez; guncelleme oncesi yedek alinir." "DarkGray"

# ------------------------------------------------------------------ 1. prerequisites
Step "On kosullar"
function Test-TranscriptSdk {
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { return $false }
    $sdk = & dotnet --version
    $runtime = & dotnet --list-runtimes
    return ($sdk -match '^(8|9|[1-9][0-9]+)\.' -and
        ($runtime -match '^Microsoft\.AspNetCore\.App 8\.') -and ($runtime -match '^Microsoft\.NETCore\.App 8\.'))
}
if (-not (Test-TranscriptSdk)) {
    [void](Try-Winget "Microsoft.DotNet.SDK.8" ".NET 8 SDK")
    if (-not (Test-TranscriptSdk)) { Fail ".NET 8 SDK ve ASP.NET Core 8 runtime gerekli." }
}
. (Join-Path $PSScriptRoot 'database.ps1')
Say "  SDK $(dotnet --version) / .NET 8 runtime"
Step "Paketler ve derleme (veritabanindan once)"
$project = Join-Path $Root "TranscriptWeb/TranscriptWeb.csproj"
$app = Join-Path $Root "app"
if ($PrivateDemo) {
    $app = Join-Path $Root "demo-app"
    if (Test-Path (Join-Path $app 'appsettings.Local.json')) { throw 'Demo already installed. Use OBS.cmd.' }
}
if ($isolated) { $app = Join-Path $Root "logs\$Db\app" }
$publish = Join-Path $LogDir "staged"
& dotnet restore $project --nologo *> (Join-Path $LogDir "restore.log")
if ($LASTEXITCODE) { Get-Content (Join-Path $LogDir "restore.log") -Tail 12; Fail "NuGet paketleri yuklenemedi. Veritabanina dokunulmadi." }
& dotnet publish $project --no-restore -c Release -o $publish --nologo -v q *> (Join-Path $LogDir "publish.log")
if ($LASTEXITCODE) { Get-Content (Join-Path $LogDir "publish.log") -Tail 25; Fail "Derleme basarisiz. Veritabanina dokunulmadi." }

# ------------------------------------------------------------------ 2. SQL Server
Step "SQL Server bulunuyor"
if ($SqlUser -and !$env:SQLCMDPASSWORD) {
    $cred = New-Object Management.Automation.PSCredential($SqlUser,(Read-Host "SQL password" -AsSecureString))
    $env:SQLCMDPASSWORD = $cred.GetNetworkCredential().Password
}
function Sql([string]$query, [string]$database = "master") {
    Invoke-TranscriptScalar (New-TranscriptConnectionString $script:Server $database $SqlUser) $query
}
$candidates = if ($Server) { @($Server) } else { @("localhost", ".\SQLEXPRESS", "(localdb)\MSSQLLocalDB") }
$found = $null
foreach ($c in $candidates) {
    $script:Server = $c
    try { if ((Sql "SELECT 1") -eq "1") { $found = $c; break } } catch { Write-Warning "$c : $($_.Exception.Message)" }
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
    $catalog = if ($file -eq '00_create_database.sql') { 'master' } else { $Db }
    try {
        Invoke-TranscriptFile (New-TranscriptConnectionString $Server $catalog $SqlUser) (Join-Path $Root $file) $catalog
        Set-Content -LiteralPath $log -Value "OK $file"
    } catch { Set-Content -LiteralPath $log -Value $_.Exception.Message; throw }
}
function Backup-Db {
    $dir = Sql "SELECT CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(400))"
    if (-not $dir) { $dir = "C:\Temp" }
    $file = Join-Path $dir ("TranscriptDB_kurulum_" + [Guid]::NewGuid().ToString("N") + ".bak")
    $literal = $file.Replace("'","''")
    Say "  Yedek aliniyor: $file"
    [void](Sql "BACKUP DATABASE [$Db] TO DISK = N'$literal' WITH COPY_ONLY, CHECKSUM")
    [void](Sql "RESTORE VERIFYONLY FROM DISK = N'$literal' WITH CHECKSUM")
    return $file
}
$base = @("00_create_database.sql", "01_schema.sql", "02_indexes.sql", "03_functions_views.sql", "04_procedures_core.sql",
          "04_procedures_grading.sql", "04_procedures_reports.sql", "05_triggers.sql", "06_security.sql", "07_seed_config.sql",
          "08b_audit_logging.sql", "10_v2_schema.sql", "11_v2_procedures.sql")

$exists = (Sql "SELECT CASE WHEN DB_ID(N'$Db') IS NULL THEN 0 ELSE 1 END") -eq "1"
$demo = $false
if ($PrivateDemo) {
    if ($exists) { throw 'New demo name collision.' }
    [void](Sql "CREATE DATABASE [$Db]")
    $base = $base | Where-Object { $_ -ne '00_create_database.sql' }
}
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
if ($isolated) {
    if (!$exists -or (Sql 'SELECT COUNT(*) FROM sys.tables WHERE is_ms_shipped=0' $Db) -ne 0) {
        throw 'Expected a pre-created empty test database.'
    }
    $base = $base | Where-Object { $_ -ne '00_create_database.sql' }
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
if (!$isolated -and (!$exists -or (Sql "SELECT CASE WHEN OBJECT_ID(N'dbo.Schema_Migrations') IS NULL THEN 0 ELSE 1 END" $Db) -eq 1)) {
    foreach ($migration in Get-ChildItem "$Root\migrations\*.sql" | Sort-Object Name) {
        Run-Script ("migrations/" + $migration.Name)
    }
    if (!$exists -and $demo) { Run-Script "demo/University.sql"; Run-Script "demo/University_Quota.sql" }
}

# ------------------------------------------------------------------ 4. web application
Step "Uygulama dosyalari"
[void][IO.Directory]::CreateDirectory($app)
Get-ChildItem -LiteralPath $publish -Force | Copy-Item -Destination $app -Recurse -Force
$cs = New-TranscriptConnectionString $Server $Db $SqlUser
if ($SqlUser) { Say "  SQL parolasi yerel appsettings.Local.json dosyasina yazildi. Bu dosyayi paylasmayin." "Yellow" }
$local = @{ ConnectionStrings = @{ TranscriptDb = $cs }; Demo = @{ ShowAccounts = $demo; Academic = ($demo -and !$isolated -and (Sql "SELECT COUNT(*) FROM dbo.Users WHERE username=N'nova.13'" $Db) -gt 0) } } | ConvertTo-Json -Depth 4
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
    if ($isolated -or $PrivateDemo) { $env:ConnectionStrings__TranscriptDb = $cs }
    Push-Location $app
    & dotnet (Join-Path $app "TranscriptWeb.dll") seed-demo-passwords
    $code = $LASTEXITCODE
    Pop-Location
    Remove-Item Env:\TDB_DEMO_PASSWORD
    if ($code -ne 0) { Fail "Demo parolalari atanamadi." }
}

Step "Kurulum tamamlandi"
if ($PrivateDemo) { Say "  OBS.cmd her acilista bu ayri demoyu kullanir." "Green" }
else { Say "  Baslatmak icin Baslat.cmd dosyasini cift tiklayin." "Green" }
if ($demo) { Say "  Demo kullanicilari: admin, registrar, akara (ogretim uyesi), ayse.yildiz (ogrenci) ... (README.md)" }
Say "  Kayitlar: $LogDir" "DarkGray"
