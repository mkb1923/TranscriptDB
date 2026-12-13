# Windows PowerShell 5.1 / System.Data.SqlClient. Each input file keeps its own
# connection across GO batches so session-local tables and procedures survive.
function New-TranscriptConnectionString {
    param([string]$Instance, [string]$Catalog, [string]$Login)
    $b = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    $b['Data Source'] = $Instance
    $b['Initial Catalog'] = $Catalog
    $b['Connect Timeout'] = 8
    $b['Application Name'] = 'TranscriptDB installer'
    $b['TrustServerCertificate'] = $true
    $b['Pooling'] = $false
    if ($Login) {
        $b['User ID'] = $Login
        $b['Password'] = $env:SQLCMDPASSWORD
    } else { $b['Integrated Security'] = $true }
    return $b.ConnectionString
}

function Invoke-TranscriptScalar {
    param([string]$ConnectionString, [string]$Query)
    $cn = New-Object System.Data.SqlClient.SqlConnection $ConnectionString
    try {
        $cn.Open()
        $cmd = $cn.CreateCommand()
        $cmd.CommandText = $Query
        $cmd.CommandTimeout = 300
        return $cmd.ExecuteScalar()
    } finally { $cn.Dispose() }
}

function Get-TranscriptBatches {
    param([string]$Source, [string]$Catalog)
    if ($Catalog -eq 'master') {
        if ($Source -notmatch '(?im)^    CREATE DATABASE TranscriptDB;') { throw 'Only the bootstrap script may use master.' }
    } elseif ($Catalog -cnotmatch '^TranscriptDB(?:_(?:Test|Demo)_[a-f0-9]{32})?$') { throw 'Invalid database target.' }
    if ($Source -match '(?im)^\s*(:\w+|!!|GO[ \t]+\d+)') { throw 'Unsupported SQLCMD directive.' }
    if ($Catalog -like 'TranscriptDB_Test_*' -or $Catalog -like 'TranscriptDB_Demo_*') {
        $uses = [regex]::Matches($Source,'(?im)^[ \t]*USE\b[^\r\n]*')
        if ($uses.Count -ne 1 -or $uses[0].Value.Trim() -ine 'USE TranscriptDB;' -or
            $Source -match '(?im)^\s*(?:CREATE|ALTER|DROP)\s+DATABASE\b') {
            throw 'Unexpected database routing in a test input.'
        }
    }
    # Do not rewrite comments, lock names, string constants or test expectations.
    $sql = $Source -replace '(?im)^[ \t]*USE[ \t]+TranscriptDB;[ \t]*\r?$', "USE [$Catalog];"
    foreach ($part in ($sql -split '(?im)^[ \t]*GO[ \t]*(?:--[^\r\n]*)?\r?$')) {
        if ($part.Trim()) { $part }
    }
}

function Invoke-TranscriptFile {
    param([string]$ConnectionString, [string]$File, [string]$Catalog, [hashtable]$Results)
    $source = [IO.File]::ReadAllText($File)
    $batches = @(Get-TranscriptBatches $source $Catalog)
    $cn = New-Object System.Data.SqlClient.SqlConnection $ConnectionString
    $index = 0
    try {
        $cn.Open()
        if ($cn.Database -ne $Catalog) { throw 'SQL connection target mismatch.' }
        $cmd = $cn.CreateCommand()
        $cmd.CommandTimeout = 300
        $cmd.CommandText = 'SET ANSI_NULLS ON; SET ANSI_WARNINGS ON; SET QUOTED_IDENTIFIER ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;'
        [void]$cmd.ExecuteNonQuery()
        foreach ($batch in $batches) {
            $index++
            $cmd.CommandText = $batch
            if ($null -eq $Results) { [void]$cmd.ExecuteNonQuery(); continue }
            $reader = $cmd.ExecuteReader()
            try {
                do {
                    if ($reader.FieldCount -lt 3 -or $reader.GetName(1) -ne 'result' -or
                        $reader.GetName(0) -notin @('test_code','id')) { continue }
                    while ($reader.Read()) {
                        $key = [string]$reader[0]
                        $outcome = [string]$reader[1]
                        if ($Results.ContainsKey($key)) { throw "Duplicate test $key" }
                        if ([string]$reader[2] -match '\bskipped\b') { $outcome = 'SKIP' }
                        if ($outcome -notin @('PASS','FAIL','SKIP')) { throw "Invalid outcome for $key" }
                        $Results[$key] = $outcome
                        if ($outcome -ne 'PASS') { Write-Host "$key $outcome $($reader[2]) $($reader[3])" }
                    }
                } while ($reader.NextResult())
            } finally { $reader.Dispose() }
        }
    } catch { throw "$([IO.Path]::GetFileName($File)) batch $index : $($_.Exception.Message)" }
    finally { $cn.Dispose() }
}

function New-TranscriptFixture {
    param([string]$Master)
    $name = 'TranscriptDB_Test_' + [Guid]::NewGuid().ToString('N')
    # CREATE must succeed. Never drop or reuse a database found on this server.
    [void](Invoke-TranscriptScalar $Master "CREATE DATABASE [$name]")
    return $name
}

function Remove-TranscriptFixture {
    param([string]$Master, [string]$Name)
    if ($Name -cnotmatch '^TranscriptDB_Test_[0-9a-f]{32}$') { throw 'Refusing to remove a non-fixture database.' }
    # A busy database is left intact. Do not terminate other sessions.
    [void](Invoke-TranscriptScalar $Master "DROP DATABASE [$Name]")
}

function Get-TranscriptBaseFiles {
    '01_schema.sql','02_indexes.sql','03_functions_views.sql','04_procedures_core.sql',
    '04_procedures_grading.sql','04_procedures_reports.sql','05_triggers.sql','06_security.sql','07_seed_config.sql'
}

function Get-TranscriptDemoFiles {
    (Get-TranscriptBaseFiles) + @('08b_audit_logging.sql','10_v2_schema.sql','11_v2_procedures.sql',
        '12_v2_demo_data.sql','TranscriptWeb/Tools/create_app_user.sql')
}
