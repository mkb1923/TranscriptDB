# Local checks without SQL Server or package downloads.
[CmdletBinding()]
param([string]$ScriptDom)
$ErrorActionPreference='Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'tools/database.ps1')
if (!$ScriptDom) {
    $ScriptDom = Get-ChildItem "$env:ProgramFiles\Microsoft Visual Studio\*\*\Common7\IDE\Extensions\Microsoft\SQLCommon\Microsoft.SqlServer.TransactSql.ScriptDom.dll" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if ($ScriptDom) {
    Add-Type -Path $ScriptDom
    $parser=[Microsoft.SqlServer.TransactSql.ScriptDom.TSql160Parser]::new($true)
} else { Write-Warning 'ScriptDom not found. SQL parser checks skipped.' }
$target = 'TranscriptDB_Test_' + [Guid]::NewGuid().ToString('N')
$files = @(Get-TranscriptDemoFiles) + @('00_create_database.sql','08_demo_data.sql','09_tests.sql','13_v2_tests.sql','tools/upgrade_checks.sql')
$files += @(Get-ChildItem "$root/migrations/*.sql","$root/tests/*.sql","$root/demo/*.sql" | ForEach-Object { $_.FullName.Substring($root.Length + 1) })
$total = 0
foreach ($f in $files) {
    $source = [IO.File]::ReadAllText((Join-Path $root $f))
    $catalog = if ($f -eq '00_create_database.sql') {'master'} else {$target}
    $parts = @(Get-TranscriptBatches $source $catalog)
    if ($catalog -ne 'master') {
        $rewritten = $parts -join [Environment]::NewLine
        if (!$rewritten.Contains("USE [$target];") -or $rewritten -match '(?im)^\s*USE\s+TranscriptDB\b') {
            throw "Unisolated test script: $f"
        }
    }
    if ($ScriptDom) {
        $errors = $null
        $syntax = $parser.Parse([IO.StringReader]::new($source), [ref]$errors)
        if ($errors.Count) { throw "$f source line $($errors[0].Line): $($errors[0].Message)" }
        if ($syntax.Batches.Count -ne $parts.Count) { throw "Source batch mismatch: $f" }
        foreach ($batch in $parts) {
            $errors=$null
            $null=$parser.Parse([IO.StringReader]::new($batch), [ref]$errors)
            if ($errors.Count) { throw "$f invalid after substitution: $($errors[0].Message)" }
        }
    }
    $total += $parts.Count
}
Write-Host "PASS: $($files.Count) SQL inputs, $total batches, test catalog substitution."
foreach ($case in @(@('09_tests.sql','T',1,134),@('13_v2_tests.sql','V',0,123))) {
    $src = [IO.File]::ReadAllText((Join-Path $root $case[0]))
    $ids = [regex]::Matches($src, ("'("+$case[1]+"[0-9]+)'")) | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    $expected = $case[2]..$case[3] | ForEach-Object { $case[1]+$_.ToString('00') }
    if (Compare-Object $expected $ids) { throw "Changed test inventory: $($case[0])" }
    Write-Host "PASS: $($ids.Count) $($case[1]) identifiers present (inventory only)."
}
foreach ($unsafe in @('USE master;','USE TranscriptDB; USE master;', ("USE TranscriptDB;"+[Environment]::NewLine+"DROP DATABASE demo;"))) {
    $refused=$false
    try { $null = Get-TranscriptBatches $unsafe $target } catch { $refused=$true }
    if (!$refused) { throw 'Invalid fixture routing was accepted.' }
}
# Mock only the SQL transport for the teardown guard. Never connect during this check.
function Invoke-TranscriptScalar([string]$cs,[string]$q) { $script:lastQuery=$q }
foreach ($invalid in @('TranscriptDB',('TranscriptDB_Demo_'+[guid]::NewGuid().ToString('N')),'TranscriptDB_Test','master','',($target+'x'))) {
    $script:lastQuery=$null
    try { Remove-TranscriptFixture 'offline' $invalid } catch {
        if ($_.Exception.Message -notlike 'Refusing*') { throw }
    }
    if ($script:lastQuery) { throw 'Unsafe cleanup target accepted.' }
}
Remove-TranscriptFixture 'offline' $target
if ($script:lastQuery -cne "DROP DATABASE [$target]") { throw 'Unexpected fixture cleanup.' }
Write-Host 'PASS: cleanup rejects working, shared and malformed database names.'
foreach ($ps in Get-ChildItem -Path "$root\tools\*.ps1","$root\tests\*.ps1","$root\*.ps1") {
    $tokens=$null
    $errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($ps.FullName,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw "$($ps.Name) $($errors[0].Message)" }
}
Write-Host 'PASS: PowerShell parsing.'
if (Get-Command node -ErrorAction SilentlyContinue) {
    foreach ($js in Get-ChildItem -Path "$root\TranscriptWeb\wwwroot\js\*.js","$root\tests\*.mjs") {
        & node --check $js.FullName
        if ($LASTEXITCODE) { throw "Invalid JavaScript: $($js.Name)" }
    }
    Write-Host 'PASS: JavaScript parsing.'
} else { Write-Warning 'Node unavailable. JavaScript parsing skipped.' }
& dotnet run --project (Join-Path $root 'tests/Offline/Offline.csproj') --configuration Release
if ($LASTEXITCODE) { throw 'Offline application checks failed.' }
