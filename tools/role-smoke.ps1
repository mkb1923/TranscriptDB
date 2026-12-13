# Four clean browser contexts on an isolated, freshly seeded Windows-auth database.
[CmdletBinding()]
param([string]$Server = '(localdb)\MSSQLLocalDB')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'database.ps1')
if (!(Get-Command node -ErrorAction SilentlyContinue) -or !(Test-Path (Join-Path $root 'tests/node_modules/playwright-core/package.json'))) {
    throw 'Install Node.js and run npm install --prefix tests --ignore-scripts before the browser check.'
}
$bundle=Join-Path $root ('logs\browser-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bundle)
& dotnet publish (Join-Path $root 'TranscriptWeb/TranscriptWeb.csproj') -c Release -o $bundle --nologo
if ($LASTEXITCODE) { throw 'Publish failed before database creation.' }
$app=Join-Path $bundle 'TranscriptWeb.dll'
$master=New-TranscriptConnectionString $Server master
$db=$null
$proc=$null
$save=@{}
foreach ($key in @('TDB_DEMO_PASSWORD','TDB_SMOKE_URL','ConnectionStrings__TranscriptDb','ASPNETCORE_URLS','ASPNETCORE_ENVIRONMENT','Database__ImpersonateUser','Database__RequireRestrictedUser')) {
    $save[$key]=[Environment]::GetEnvironmentVariable($key,'Process')
}
try {
    $db=New-TranscriptFixture $master
    $cs=New-TranscriptConnectionString $Server $db
    foreach ($f in Get-TranscriptDemoFiles) { Invoke-TranscriptFile $cs (Join-Path $root $f) $db }
    $env:ConnectionStrings__TranscriptDb=$cs
    $env:Database__ImpersonateUser='transcript_app'
    $env:Database__RequireRestrictedUser='true'
    $secret=[Guid]::NewGuid().ToString('N')
    $env:TDB_DEMO_PASSWORD=$secret
    Push-Location $bundle
    try { & dotnet $app seed-demo-passwords; if ($LASTEXITCODE) { throw 'Demo initialization failed.' } }
    finally { Pop-Location }
    $env:TDB_DEMO_PASSWORD=$null
    $env:ASPNETCORE_ENVIRONMENT='Production'
    $env:ASPNETCORE_URLS='http://127.0.0.1:0'
    $log=Join-Path $bundle 'web.log'
    $proc=Start-Process -FilePath dotnet -ArgumentList ('"'+$app+'"') -WorkingDirectory $bundle -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError (Join-Path $bundle 'web-errors.log')
    $env:TDB_SMOKE_URL=$null
    for ($i=0;$i -lt 120;$i++) {
        if ($proc.HasExited) { throw "Web startup failed. Inspect $bundle" }
        if ((Get-Content -Raw -LiteralPath $log) -match 'Now listening on:\s+(http://127\.0\.0\.1:\d+)') {
            $env:TDB_SMOKE_URL=$Matches[1]
            break
        }
        Start-Sleep -Milliseconds 500
    }
    if (!$env:TDB_SMOKE_URL) { throw 'The test instance did not report a loopback address.' }
    $env:ConnectionStrings__TranscriptDb=$null
    $env:TDB_DEMO_PASSWORD=$secret
    & node (Join-Path $root 'tests/role-smoke.mjs')
    if ($LASTEXITCODE) { throw 'Browser verification failed.' }
} finally {
    foreach ($key in $save.Keys) { [Environment]::SetEnvironmentVariable($key,$save[$key],'Process') }
    if ($proc -and !$proc.HasExited) { $proc.Kill(); $proc.WaitForExit() }
    if ($db) { Remove-TranscriptFixture $master $db }
}
