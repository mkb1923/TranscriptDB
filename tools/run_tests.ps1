# Run the unchanged SQL suites on unique disposable databases. No sqlcmd dependency.
[CmdletBinding()]
param([string]$Server = '(localdb)\MSSQLLocalDB', [string]$SqlUser, [switch]$SqlOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'database.ps1')
$oldPassword = $env:SQLCMDPASSWORD
if ($SqlUser -and !$oldPassword) {
    $cred = New-Object Management.Automation.PSCredential($SqlUser,(Read-Host 'SQL password' -AsSecureString))
    $env:SQLCMDPASSWORD = $cred.GetNetworkCredential().Password
}
$master = New-TranscriptConnectionString $Server master $SqlUser
$logDir = Join-Path $root 'logs'
[void][IO.Directory]::CreateDirectory($logDir)
$report = Join-Path $logDir ('sql-' + [Guid]::NewGuid().ToString('N') + '.json')
$summary = [ordered]@{ timestamp = [DateTime]::UtcNow.ToString('o'); suites = @(); errors = @(); build = 'NOT RUN' }

function Invoke-TranscriptSuite {
    param([string]$Suite, [string[]]$Files, [string]$Prefix, [int]$Count, [int]$First)
    $results = @{}
    $id = $null
    $upgrade = 'NOT RUN'
    try {
        $id = New-TranscriptFixture $master
        $cs = New-TranscriptConnectionString $Server $id $SqlUser
        foreach ($file in $Files) {
            Write-Host "[$Suite] $file"
            $target = Join-Path $root $file
            if ($file -in @('09_tests.sql','13_v2_tests.sql','tests/decisions.sql','tests/quota.sql')) {
                Invoke-TranscriptFile $cs $target $id $results
                foreach ($n in $First..($First+$Count-1)) {
                    $key = $Prefix + $n.ToString('00')
                    if (!$results.ContainsKey($key)) { throw "Missing test $key" }
                }
                if ($results.Count -ne $Count) { throw 'Unexpected case count' }
            } else {
                Invoke-TranscriptFile $cs $target $id
                if ($file -eq 'tools/upgrade_checks.sql') { $upgrade = 'PASS' }
            }
        }
    } catch {
        $summary.errors += "$Suite failed: $($_.Exception.Message)"
        Write-Warning $summary.errors[-1]
    } finally {
        $passed = @($results.Values | Where-Object { $_ -eq 'PASS' }).Count
        $failed = @($results.Values | Where-Object { $_ -eq 'FAIL' }).Count
        $skipped = @($results.Values | Where-Object { $_ -eq 'SKIP' }).Count
        $missing = $Count - $results.Count
        $summary.suites += [ordered]@{name=$Suite; pass=$passed; fail=$failed; skip=$skipped; notRun=$missing; cases=$results}
        Write-Host "$Suite PASS=$passed FAIL=$failed SKIP=$skipped NOT_RUN=$missing"
        if ($Suite -eq 'original') {
            $summary.upgrade = $upgrade
            Write-Host "Upgrade checks (5 as one group): $upgrade"
        }
        if ($skipped -or $failed -or $missing) { $summary.errors += "$Suite incomplete." }
        if ($id) {
            try { Remove-TranscriptFixture $master $id }
            catch { $summary.errors += "Cleanup failed for $id. $($_.Exception.Message)" }
        }
    }
}

try {
    $legacy = (Get-TranscriptBaseFiles) + @('08_demo_data.sql','08b_audit_logging.sql','09_tests.sql',
        '10_v2_schema.sql','11_v2_procedures.sql','10_v2_schema.sql','11_v2_procedures.sql','tools/upgrade_checks.sql')
    Invoke-TranscriptSuite 'original' $legacy 'T' 134 1
    Invoke-TranscriptSuite 'v2' ((Get-TranscriptDemoFiles) + @('13_v2_tests.sql')) 'V' 124 0
    # OBS v3 regression on its own university fixture: approve / return / reject decisions.
    $v3 = @(Get-ChildItem (Join-Path $root 'migrations') -Filter '*.sql' | Sort-Object Name | ForEach-Object { 'migrations/' + $_.Name })
    Invoke-TranscriptSuite 'v3-decisions' ((Get-TranscriptDemoFiles) + $v3 + @('demo/University.sql','tests/decisions.sql')) 'D' 34 1
    # Quota demo (available / full / last seat) on its own university fixture.
    Invoke-TranscriptSuite 'v3-quota' ((Get-TranscriptDemoFiles) + $v3 + @('demo/University.sql','demo/University_Quota.sql','tests/quota.sql')) 'Q' 12 1
    if (!$SqlOnly) {
        $summary.build = 'FAIL'
        & dotnet build (Join-Path $root 'TranscriptWeb/TranscriptWeb.csproj') --nologo -v q
        if ($LASTEXITCODE) { $summary.errors += 'Build failed' }
        else { $summary.build = 'PASS' }
    }
} finally {
    $env:SQLCMDPASSWORD = $oldPassword
    $summary | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $report -Encoding utf8
    Write-Host "Results: $report"
}
if ($summary.errors.Count) { throw ($summary.errors -join [Environment]::NewLine) }
Write-Host 'All requested checks passed.'
