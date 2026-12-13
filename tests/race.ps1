# Two sessions contend for a last seat, each with a two-item package.
function Test-LastSeat([string]$Connection) {
    $catalog=([Data.SqlClient.SqlConnectionStringBuilder]::new($Connection)).InitialCatalog
    if ($catalog -cnotmatch '^TranscriptDB_Test_[a-f0-9]{32}$') { throw 'Fixture only.' }
    $setup=@"
DECLARE @sid int=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A');
UPDATE dbo.Course_Offerings SET capacity=1+(SELECT COUNT(*) FROM obs.Seats WHERE section_id=@sid)
WHERE offering_id=@sid;
INSERT obs.Basket(member_id,term,state)
SELECT m.id,v.term,'Draft' FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student
CROSS JOIN obs.Sections v WHERE s.student_number IN('NV100016','NV100017') AND v.id=@sid;
INSERT obs.BasketItem(basket,section_id)
SELECT b.id,v.id FROM obs.Basket b JOIN obs.Membership m ON b.member_id=m.id JOIN dbo.Students s ON s.student_id=m.student
CROSS JOIN obs.Sections v WHERE s.student_number IN('NV100016','NV100017') AND v.code IN('N1101','N1102') AND v.section='A';
"@
    [void](Invoke-TranscriptScalar $Connection $setup)
    $sessions=@()
    try {
        foreach($student in 16,17){
            $cn=[Data.SqlClient.SqlConnection]::new($Connection)
            $cn.Open()
            $cmd=$cn.CreateCommand()
            $cmd.CommandTimeout=120
            $cmd.CommandText=@"
DECLARE @a int,@payload nvarchar(max);
SELECT @a=s.user_id,@payload=CONCAT('{"mid":',b.member_id,',"id":',b.id,'}') FROM dbo.Students s JOIN obs.Membership m ON m.student=s.student_id
JOIN obs.Basket b ON b.member_id=m.id WHERE s.student_number='NV1000$student';
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@a;
WAITFOR DELAY '00:00:00.250';
EXEC obs.ApplyChange @a,'submit',@payload;
"@
            $sessions+=@{ connection=$cn; operation=$cmd.ExecuteNonQueryAsync() }
        }
        $ok=0
        $blocked=0
        foreach($s in $sessions){
            try { [void]$s.operation.GetAwaiter().GetResult(); $ok++ }
            catch { if ($_.Exception.GetBaseException().Number -ne 51203) { throw }; $blocked++ }
        }
        if ($ok -ne 1 -or $blocked -ne 1) { throw 'Unexpected last-seat result.' }
        $outcome=Invoke-TranscriptScalar $Connection @"
SELECT COUNT(*) FROM obs.Seats t JOIN dbo.Students s ON s.student_id=t.student
WHERE t.reserved=1 AND s.student_number IN('NV100016','NV100017')
"@
        if ($outcome -ne 2) { throw 'Unexpected number of reserved items.' }
        Write-Host 'PASS two sessions, one last seat, no partial hold'
    } finally { foreach($s in $sessions){ $s.connection.Dispose() } }
}
