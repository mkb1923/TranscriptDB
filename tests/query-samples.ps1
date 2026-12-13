# Use an unchanged disposable fixture on both sides of migration 013.
function Measure-AcademicQueries([string]$ConnectionString,[string]$Stage,[string]$Directory) {
    $sql = [ordered]@{
        registration = "SELECT section_id,eligibility FROM obs.BasketOptions WHERE member_id=@first ORDER BY section_id FOR JSON PATH"
        transcript = "SELECT enrollment,code,letter,points,credits,ects FROM obs.Record WHERE member_id=@senior ORDER BY enrollment FOR JSON PATH"
        graduation = "SELECT cgpa,ects,eligible FROM obs.Progress WHERE member_id=@senior FOR JSON PATH"
    }
    $prefix = "DECLARE @first int, @senior int;
    SELECT @first=MAX(CASE WHEN student_number='NV100013' THEN m.id END),
           @senior=MAX(CASE WHEN student_number='NV100002' THEN m.id END)
    FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student
    WHERE student_number IN ('NV100013','NV100002');"
    $evidence = [ordered]@{
        context = Invoke-TranscriptScalar $ConnectionString "SELECT (SELECT CAST(SERVERPROPERTY('ProductVersion') AS varchar(50)) AS engine, SYSDATETIMEOFFSET() AS measured, (SELECT COUNT(*) FROM dbo.Students) AS students, (SELECT COUNT(*) FROM dbo.Courses) AS courses, (SELECT COUNT(*) FROM obs.Attempt) AS attempts FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)"
        stage = $Stage
        queries = @()
    }
    $answers = [ordered]@{}
    foreach ($item in $sql.GetEnumerator()) {
        # The outer scalar keeps the complete JSON in one row.
        $query = $prefix + " SELECT (" + $item.Value + ")"
        $answer = Invoke-TranscriptScalar $ConnectionString $query
        if (!$answer -or $answer -eq '[]') { throw "No fixture rows for $($item.Key)" }
        $answers[$item.Key] = $answer
        $samples = foreach ($iteration in 1..3) {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $again = Invoke-TranscriptScalar $ConnectionString $query
            $watch.Stop()
            if ($again -cne $answer) { throw "Unstable query result: $($item.Key)" }
            [math]::Round($watch.Elapsed.TotalMilliseconds,3)
        }
        $evidence.queries += [ordered]@{ name=$item.Key; sql=$query; milliseconds=$samples }
    }
    $evidence | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $Directory "queries-$Stage.json")
    return ($answers | ConvertTo-Json -Compress)
}
