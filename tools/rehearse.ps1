# Only locally hosted, disposable databases. Run this script in its own PowerShell process.
[CmdletBinding()]
param([string]$Server='(localdb)\MSSQLLocalDB')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
. "$PSScriptRoot\database.ps1"
$master=New-TranscriptConnectionString $Server master
$run=Join-Path $root ('logs\rehearsal-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($run)
$backup=Join-Path $run 'demo.bak'
$disk=$backup.Replace("'","''")
$owned=New-Object 'System.Collections.Generic.List[string]'
$secret=[Guid]::NewGuid().ToString('N')
$env:TDB_DEMO_PASSWORD=$null
$env:Database__ImpersonateUser='transcript_app'
$env:Database__RequireRestrictedUser='true'
$env:ConnectionStrings__TranscriptDb=$null
$env:TDB_EVIDENCE=$run
$env:ASPNETCORE_ENVIRONMENT='Production'

function Get-TranscriptHistoryHashes([string]$Catalog) {
    $connection=New-TranscriptConnectionString $Server $Catalog
    $tables=[ordered]@{
        'dbo.Students'='student_id'; 'dbo.Enrollments'='enrollment_id'
        'dbo.Courses'='course_id'; 'dbo.Course_Offerings'='offering_id'
        'dbo.Assessment_Results'='result_id'; 'dbo.Final_Grades'='final_grade_id'
        'dbo.Grade_Scales'='grade_scale_id'; 'dbo.Attendance_Records'='session_id,enrollment_id'
        'dbo.Graduation_Records'='student_id'; 'dbo.Registration_Requests'='request_id'
        'dbo.Grade_Correction_Requests'='request_id'; 'dbo.Transcript_Requests'='request_id'
        'audit.Audit_Log'='audit_id'
    }
    foreach ($table in $tables.Keys) {
        $order=$tables[$table]
        $hash=Invoke-TranscriptScalar $connection "SELECT CONVERT(varchar(64), HASHBYTES('SHA2_256', (SELECT * FROM $table ORDER BY $order FOR JSON PATH, INCLUDE_NULL_VALUES)), 2)"
        if (!$hash) { throw "Missing history hash for $table" }
        "$table $hash"
    }
}
function Assert-History([string]$Catalog,[string]$Stage) {
    $actual=@(Get-TranscriptHistoryHashes $Catalog)
    $actual | Set-Content "$run\$Stage.txt" -Encoding utf8
    if (Compare-Object $before $actual) { throw "Historical content changed at $Stage" }
    Write-Host "PASS $Stage - all $($actual.Count) historical hashes agree"
}
function Restore-Copy {
    $name='TranscriptDB_Test_'+[Guid]::NewGuid().ToString('N')
    $mdf=(Join-Path $run "$name.mdf").Replace("'","''")
    $ldf=(Join-Path $run "$name.ldf").Replace("'","''")
    # No REPLACE, no existing target. All logical names came from our CREATE DATABASE.
    [void](Invoke-TranscriptScalar $master @"
IF DB_ID(N'$name') IS NOT NULL THROW 51002, 'Target exists.', 1;
RESTORE DATABASE [$name] FROM DISK=N'$disk' WITH CHECKSUM, RECOVERY,
    MOVE N'$logicalData' TO N'$mdf', MOVE N'$logicalLog' TO N'$ldf';
"@)
    $owned.Add($name)
    return $name
}
function Test-Installation([string]$Catalog,[string]$Stage) {
    $env:ConnectionStrings__TranscriptDb=New-TranscriptConnectionString $Server $Catalog
    $env:TDB_STAGE=$Stage
    & "$PSScriptRoot\start.ps1" -NoBrowser -FixtureId $fixture -Probe {
        param($address)
        if ($Stage -eq 'empty') { Write-Host 'PASS no-demo login page'; return }
        $env:TDB_SMOKE_URL=$address
        $env:TDB_DEMO_PASSWORD=$secret
        try {
            & node "$root\tests\role-smoke.mjs"
            if ($LASTEXITCODE) { throw "Browser checks failed for $Stage" }
        } finally { $env:TDB_DEMO_PASSWORD=$null }
    }
}
function Install-Fixture([switch]$Empty) {
    $catalog=New-TranscriptFixture $master
    $owned.Add($catalog)
    $id=$catalog.Substring('TranscriptDB_Test_'.Length)
    $env:TDB_DEMO_PASSWORD=$secret
    $extra=@()
    if ($Empty) { $extra+= '-NoDemo' }
    try {
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PSScriptRoot\setup.ps1" -Server $Server -FixtureId $id @extra | Out-Host
        if ($LASTEXITCODE) { throw 'Isolated setup failed.' }
    } finally { $env:TDB_DEMO_PASSWORD=$null }
    return $catalog
}

try {
    Write-Host "Evidence: $run"
    $source=Install-Fixture
    $fixture=[guid]::ParseExact($source.Substring('TranscriptDB_Test_'.Length),'N')
    $src=New-TranscriptConnectionString $Server $source
    Test-Installation $source 'before'
    $ready=Invoke-TranscriptScalar $src "SELECT CASE WHEN EXISTS (SELECT 1 FROM dbo.Graduation_Records)
      AND EXISTS(SELECT 1 FROM dbo.Transcript_Requests WHERE request_status='Issued' AND snapshot_json IS NOT NULL)
      AND EXISTS(SELECT 1 FROM dbo.Registration_Requests WHERE decided_at IS NOT NULL)
      AND EXISTS(SELECT 1 FROM dbo.Final_Grades) AND EXISTS(SELECT 1 FROM audit.Audit_Log) THEN 1 ELSE 0 END"
    if ($ready -ne 1) { throw 'Fixture lacks historical evidence.' }
    $before=@(Get-TranscriptHistoryHashes $source)
    $before | Set-Content "$run\before.txt" -Encoding utf8
    $logicalData=(Invoke-TranscriptScalar $src 'SELECT name FROM sys.database_files WHERE file_id=1').Replace("'","''")
    $logicalLog=(Invoke-TranscriptScalar $src 'SELECT name FROM sys.database_files WHERE file_id=2').Replace("'","''")
    [void](Invoke-TranscriptScalar $master "BACKUP DATABASE [$source] TO DISK=N'$disk' WITH COPY_ONLY,CHECKSUM")
    [void](Invoke-TranscriptScalar $master "RESTORE VERIFYONLY FROM DISK=N'$disk' WITH CHECKSUM")
    $copy=Restore-Copy
    Assert-History $copy 'restored-before'
    $cs=New-TranscriptConnectionString $Server $copy
    foreach ($round in 1,2) {
        foreach ($file in (Get-ChildItem "$root\migrations\*.sql" | Sort-Object Name)) {
            Invoke-TranscriptFile $cs $file.FullName $copy
        }
        Assert-History $copy "upgrade-$round"
        $manifest=Invoke-TranscriptScalar $cs "SELECT (SELECT * FROM dbo.Schema_Migrations ORDER BY migration_id FOR JSON PATH) + (SELECT * FROM dbo.Legacy_Review ORDER BY entity,entity_id,reason FOR JSON PATH)"
        if ($round -eq 1) { $first=$manifest }
        elseif (!$manifest -or $first -cne $manifest) { throw 'Migration changed on retry.' }
    }
    $report=Invoke-TranscriptScalar $cs "SELECT (SELECT entity,entity_id,reason FROM dbo.Legacy_Review ORDER BY entity,entity_id,reason FOR JSON PATH)"
    if (!$report -or $report -eq '[]') { throw 'Missing legacy review.' }
    $report | Set-Content "$run\review.json" -Encoding utf8
    Invoke-TranscriptFile $cs "$root\tests\notices.sql" $copy
    Write-Host 'PASS exam commit, rollback, retry and instructor scope'
    $env:TDB_AUDIENCE=Invoke-TranscriptScalar $cs @"
SELECT (SELECT TOP(1) iu.username AS instructor, su.username AS recipient, e.offering_id AS offering,
       outsider.username AS outsider, outsider.student_id AS otherStudent
FROM dbo.Enrollments e
JOIN dbo.Students s ON s.student_id=e.student_id
JOIN dbo.Users su ON su.user_id=s.user_id
JOIN dbo.Offering_Instructors oi ON oi.offering_id=e.offering_id
JOIN dbo.Instructors i ON i.instructor_id=oi.instructor_id
JOIN dbo.Users iu ON iu.user_id=i.user_id
CROSS APPLY (SELECT TOP(1) u.username,t.student_id FROM dbo.Students t JOIN dbo.Users u ON u.user_id=t.user_id
    WHERE dbo.fn_HasRole(t.user_id,N'Student')=1
      AND NOT EXISTS(SELECT 1 FROM dbo.Enrollments other WHERE other.offering_id=e.offering_id AND other.student_id=t.student_id)
    ORDER BY t.student_id) outsider
WHERE e.enrollment_status='Registered' AND dbo.fn_HasRole(s.user_id,N'Student')=1
  AND dbo.fn_IsAssignedInstructor(i.user_id,e.offering_id)=1 AND dbo.fn_HasRole(i.user_id,N'Registrar')=0
ORDER BY e.offering_id,e.student_id,i.instructor_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
"@
    if (!$env:TDB_AUDIENCE) { throw 'No section with an eligible audience and outsider.' }
    Test-Installation $copy 'upgraded'
    $after=@(Get-TranscriptHistoryHashes $copy)
    if (Compare-Object ($before | Where-Object { $_ -notlike 'audit.*' }) ($after | Where-Object { $_ -notlike 'audit.*' })) {
        throw 'Academic records changed during access review.'
    }
    Write-Host 'PASS academic history retained after role changes'
    Test-Installation $copy 'catalog'
    Invoke-TranscriptFile $cs "$root\tests\catalog.sql" $copy
    $snapshotQuery="SELECT (SELECT o.offering_id,o.grading_scheme_id,p.local_credits,p.ects
        FROM dbo.Course_Offerings o JOIN dbo.Offering_Credits p ON p.offering_id=o.offering_id
        ORDER BY o.offering_id FOR JSON PATH)"
    $snapshot=Invoke-TranscriptScalar $cs $snapshotQuery
    Invoke-TranscriptFile $cs "$root\migrations\003_catalog.sql" $copy
    Invoke-TranscriptFile $cs "$root\migrations\004_intake.sql" $copy
    Invoke-TranscriptFile $cs "$root\tests\catalog.sql" $copy
    if ($snapshot -cne (Invoke-TranscriptScalar $cs $snapshotQuery)) { throw 'Offering terms changed on retry.' }
    Write-Host 'PASS catalog constraints and credit snapshots after repeated migration'
    . "$root\tests\race.ps1"
    . "$root\tests\query-samples.ps1"
    foreach ($build in 1,2) {
        $university=Restore-Copy
        $demoCs=New-TranscriptConnectionString $Server $university
        foreach ($file in (Get-ChildItem "$root\migrations\*.sql" | Sort-Object Name)) {
            if ($build -eq 2 -and $file.Name -eq '013_access_paths.sql') { continue }
            Invoke-TranscriptFile $demoCs $file.FullName $university
        }
        Invoke-TranscriptFile $demoCs "$root\demo\University.sql" $university
        Invoke-TranscriptFile $demoCs "$root\demo\University_Quota.sql" $university
        if ($build -eq 2) {
            $beforeIndexes = Measure-AcademicQueries $demoCs 'before' $run
            Invoke-TranscriptFile $demoCs "$root\migrations\013_access_paths.sql" $university
            $afterIndexes = Measure-AcademicQueries $demoCs 'after' $run
            if ($beforeIndexes -cne $afterIndexes) { throw 'Academic query results changed after indexing.' }
            Write-Host 'PASS identical registration, record and graduation results before and after indexing'
        }
        Invoke-TranscriptFile $demoCs "$root\tests\academic.sql" $university
        $summary=Invoke-TranscriptScalar $demoCs "SELECT (SELECT s.student_number,m.state,p.cgpa,p.ects,p.eligible
            FROM obs.Progress p JOIN obs.Membership m ON m.id=p.member_id JOIN dbo.Students s ON s.student_id=m.student
            WHERE s.student_number BETWEEN 'NV100001' AND 'NV100012' ORDER BY s.student_number FOR JSON PATH)"
        if ($build -eq 1) { $expected=$summary }
        elseif (!$summary -or $summary -cne $expected) { throw 'Demo scenarios changed on the second build.' }
    }
    Write-Host 'PASS two independent demo builds, population, candidate and grading boundaries'
    $env:ConnectionStrings__TranscriptDb=$demoCs
    $env:TDB_DEMO_PASSWORD=$secret
    Push-Location (Join-Path $root "logs\$source\app")
    try {
        & dotnet .\TranscriptWeb.dll seed-demo-passwords
        if ($LASTEXITCODE) { throw 'Demo password initialization failed.' }
    } finally { Pop-Location; $env:TDB_DEMO_PASSWORD=$null }
    Test-Installation $university 'university'
    Test-LastSeat $demoCs
    Assert-History $source 'source-after'
    $recovered=Restore-Copy
    Assert-History $recovered 'rollback'
    Test-Installation $recovered 'recovered'
    $empty=Install-Fixture -Empty
    $fixture=[guid]::ParseExact($empty.Substring('TranscriptDB_Test_'.Length),'N')
    if ((Invoke-TranscriptScalar (New-TranscriptConnectionString $Server $empty) 'SELECT COUNT(*) FROM dbo.Users') -ne 0) { throw 'Unexpected demo users.' }
    foreach ($file in (Get-ChildItem "$root\migrations\*.sql" | Sort-Object Name)) {
        Invoke-TranscriptFile (New-TranscriptConnectionString $Server $empty) $file.FullName $empty
    }
    Test-Installation $empty 'empty'
} finally {
    $failed=@()
    foreach ($name in $owned) {
        try { Remove-TranscriptFixture $master $name } catch { $failed += $name; Write-Warning $_ }
    }
    if ($failed.Count) { throw "Incomplete cleanup: $failed" }
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup }
}
Write-Host 'PASS isolated installations, upgrade twice, separate recovery and cleanup'
