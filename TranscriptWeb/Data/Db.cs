using System.Data;
using System.Text.RegularExpressions;
using Dapper;
using Microsoft.Data.SqlClient;

namespace TranscriptWeb.Data;

/// <summary>
/// An error the user can fix: a business rule raised by a procedure with THROW 50xxx (the procedure's own text), or a
/// table constraint such as a duplicate key or CHECK violation (then <see cref="MessageKey"/> names a localized text and
/// <see cref="Exception.Message"/> is the English fallback; SQL Server's raw text is never shown).
/// </summary>
public sealed class DbRuleException(string message, int number, string? messageKey = null) : Exception(message)
{
    public int Number { get; } = number;
    public string? MessageKey { get; } = messageKey;
}

/// <summary>
/// Opens SQL Server connections (Windows Authentication, connection string from configuration only).
/// If Database:ImpersonateUser is set, every connection switches to that database user (EXECUTE AS USER),
/// so the app runs with the app_service role's rights (06_security.sql).
/// </summary>
public sealed partial class Db
{
    private readonly string _connectionString;
    private readonly string? _impersonateUser;
    private readonly IHttpContextAccessor? _http;

    public Db(IConfiguration config, IHttpContextAccessor? http = null)
    {
        _http = http;
        _connectionString = config.GetConnectionString("TranscriptDb")
            ?? throw new InvalidOperationException("ConnectionStrings:TranscriptDb is not configured.");
        var user = config["Database:ImpersonateUser"];
        if (!string.IsNullOrWhiteSpace(user))
        {
            if (!IdentifierRegex().IsMatch(user))
                throw new InvalidOperationException("Database:ImpersonateUser is not a valid identifier.");
            _impersonateUser = user;
            // WITH NO REVERT (below) makes the switch permanent for the session, so a pooled connection could not be
            // reset for reuse; pooling is turned off and every request gets a fresh, already-restricted session.
            _connectionString = new SqlConnectionStringBuilder(_connectionString) { Pooling = false }.ConnectionString;
        }
    }

    public bool IsImpersonating => _impersonateUser is not null;

    /// <summary>
    /// Startup guard: the effective database identity must not be sysadmin or db_owner. Returns the effective user name.
    /// With Database:RequireRestrictedUser = true (default) the app refuses to start otherwise.
    /// </summary>
    public async Task<string> VerifyRestrictedAsync()
    {
        await using var conn = await OpenAsync();
        var r = await conn.QueryFirstAsync<(string User, int SysAdmin, int DbOwner)>(
            "SELECT USER_NAME(), IS_SRVROLEMEMBER('sysadmin'), ISNULL(IS_MEMBER('db_owner'), 0)");
        if (r.SysAdmin == 1 || r.DbOwner == 1)
            throw new InvalidOperationException(
                $"The application's database identity '{r.User}' is sysadmin/db_owner. Set Database:ImpersonateUser to a member of app_service (see README).");
        return r.User;
    }

    public async Task<SqlConnection> OpenAsync()
    {
        var conn = new SqlConnection(_connectionString);
        await conn.OpenAsync();
        // Audit logging (08b_audit_logging.sql): the audit triggers read the signed-in user's id from SESSION_CONTEXT.
        // It is set on EVERY connection right after it is opened, from the current request's user, and marked read-only
        // so nothing later on this session can change it. No value is set when nobody is signed in (login page, startup
        // check, cookie re-check), so the log stores NULL there instead of a wrong user. Pooling is off when impersonating;
        // even with pooling, SQL Server clears SESSION_CONTEXT when a pooled connection is reset for reuse.
        var actor = ActorUserId();
        if (actor is not null)
        {
            await using var ctx = new SqlCommand(
                "EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @actor, @read_only = 1;", conn);
            ctx.Parameters.Add(new SqlParameter("@actor", SqlDbType.Int) { Value = actor.Value });
            await ctx.ExecuteNonQueryAsync();
        }
        if (_impersonateUser is not null)
        {
            // Not parameterized: inside sp_executesql the context would revert at the end of that scope.
            // The name is validated by IdentifierRegex. WITH NO REVERT: nothing later on this connection (including
            // injected SQL) can REVERT back to the Windows login's own rights.
            await using var cmd = new SqlCommand($"EXECUTE AS USER = N'{_impersonateUser}' WITH NO REVERT;", conn);
            await cmd.ExecuteNonQueryAsync();
        }
        return conn;
    }

    /// <summary>The signed-in user's id from the current request (ClaimTypes.NameIdentifier), or null.</summary>
    private int? ActorUserId()
    {
        var user = _http?.HttpContext?.User;
        if (user?.Identity?.IsAuthenticated != true) return null;
        return int.TryParse(user.FindFirst(System.Security.Claims.ClaimTypes.NameIdentifier)?.Value, out var id) ? id : null;
    }

    public async Task<List<T>> QueryAsync<T>(string sql, object? args = null, CommandType type = CommandType.Text)
    {
        await using var conn = await OpenAsync();
        try { return (await conn.QueryAsync<T>(sql, args, commandType: type)).AsList(); }
        catch (SqlException ex) when (IsRule(ex)) { throw Rule(ex); }
    }

    public async Task<T?> QuerySingleAsync<T>(string sql, object? args = null, CommandType type = CommandType.Text)
    {
        await using var conn = await OpenAsync();
        try { return await conn.QueryFirstOrDefaultAsync<T>(sql, args, commandType: type); }
        catch (SqlException ex) when (IsRule(ex)) { throw Rule(ex); }
    }

    public Task<List<T>> ProcAsync<T>(string proc, object? args = null) => QueryAsync<T>(proc, args, CommandType.StoredProcedure);

    /// <summary>Executes a write procedure. Output parameters are read from <paramref name="args"/> afterwards.</summary>
    public async Task ExecAsync(string proc, object? args = null)
    {
        await using var conn = await OpenAsync();
        try { await conn.ExecuteAsync(proc, args, commandType: CommandType.StoredProcedure); }
        catch (SqlException ex) when (IsRule(ex)) { throw Rule(ex); }
    }

    /// <summary>Procedures returning several result sets (usp_GetTranscript, usp_GetStudentStatistics ...).</summary>
    public async Task<TResult> MultiAsync<TResult>(string proc, object? args, Func<SqlMapper.GridReader, Task<TResult>> read)
    {
        await using var conn = await OpenAsync();
        try
        {
            await using var grid = await conn.QueryMultipleAsync(proc, args, commandType: CommandType.StoredProcedure);
            return await read(grid);
        }
        catch (SqlException ex) when (IsRule(ex)) { throw Rule(ex); }
    }

    /// <summary>
    /// Runs several procedure calls in one transaction on one connection: all commit or none do. The procedures keep
    /// their own BEGIN TRAN / XACT_ABORT logic; a failure inside them rolls the whole outer transaction back.
    /// </summary>
    public async Task InTransactionAsync(Func<SqlConnection, SqlTransaction, Task> work)
    {
        await using var conn = await OpenAsync();
        await using var tx = (SqlTransaction)await conn.BeginTransactionAsync();
        try
        {
            await work(conn, tx);
            await tx.CommitAsync();
        }
        catch (Exception ex)
        {
            // The server may already have rolled back (XACT_ABORT / the procedure's CATCH); then Rollback throws.
            try { if (tx.Connection is not null) await tx.RollbackAsync(); } catch (Exception) { /* keep the original error */ }
            if (ex is SqlException sql && IsRule(sql)) throw Rule(sql);
            throw;
        }
    }

    /// <summary>Executes a procedure inside <see cref="InTransactionAsync"/>.</summary>
    public static Task ExecAsync(SqlConnection conn, SqlTransaction tx, string proc, object? args = null) =>
        conn.ExecuteAsync(proc, args, tx, commandType: CommandType.StoredProcedure);

    private static bool IsRule(SqlException ex) => ex.Number >= 50000 || ConstraintKey(ex.Number) is not null;

    private static DbRuleException Rule(SqlException ex) => ConstraintKey(ex.Number) is { } key
        ? new(ConstraintFallback(key), ex.Number, key)
        : new(ex.Message, ex.Number);

    /// <summary>SQL Server errors caused by the entered values (not by the program), mapped to i18n keys.</summary>
    private static string? ConstraintKey(int number) => number switch
    {
        2627 or 2601 => "DbErrDuplicate",          // unique / primary key
        547 => "DbErrConstraint",                  // CHECK or FOREIGN KEY
        515 => "DbErrRequired",                    // NULL into NOT NULL
        2628 or 8152 => "DbErrTooLong",            // string or binary data would be truncated
        245 or 8114 or 8115 or 241 or 242 => "DbErrInvalidValue", // conversion / overflow / bad date
        _ => null
    };

    private static string ConstraintFallback(string key) => key switch
    {
        "DbErrDuplicate" => "This value already exists.",
        "DbErrConstraint" => "A value is outside the allowed range or refers to a record that does not exist.",
        "DbErrRequired" => "A required field is empty.",
        "DbErrTooLong" => "A value is too long.",
        _ => "A value is not valid."
    };

    [GeneratedRegex("^[A-Za-z_][A-Za-z0-9_]{0,127}$")]
    private static partial Regex IdentifierRegex();
}
