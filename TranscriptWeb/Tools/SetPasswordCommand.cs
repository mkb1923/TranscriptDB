using System.Data;
using System.Text;
using Dapper;
using TranscriptWeb.Data;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Tools;

/// <summary>
/// dotnet run -- set-password &lt;username&gt; [--actor admin]
/// Sets a password verifier through dbo.usp_SetPasswordHash, using an Administrator as the actor (the procedure's
/// admin path). Needed once because the demo data contains placeholder verifiers. WRITES Users.password_hash.
/// The password is read from the console without echo, never from the command line.
/// </summary>
public static class SetPasswordCommand
{
    public static async Task<int> RunAsync(string[] args)
    {
        if (args.Length < 2)
        {
            Console.Error.WriteLine("Usage: dotnet run -- set-password <username> [--actor admin]");
            return 2;
        }
        var username = args[1];
        var actor = "admin";
        var i = Array.IndexOf(args, "--actor");
        if (i > 0 && i + 1 < args.Length) actor = args[i + 1];

        var config = new ConfigurationBuilder()
            .SetBasePath(AppContext.BaseDirectory)
            .AddJsonFile("appsettings.json", optional: true)
            .AddJsonFile(Path.Combine(Directory.GetCurrentDirectory(), "appsettings.json"), optional: true)
            .AddUserSecrets(typeof(SetPasswordCommand).Assembly, optional: true)
            .AddEnvironmentVariables()
            .Build();
        var db = new Db(config);
        await db.VerifyRestrictedAsync();   // same restricted identity as the web app (transcript_app)

        var password = ReadPassword($"New password for {username}: ");
        if (password.Length < 8 || password != ReadPassword("Repeat: "))
        {
            Console.Error.WriteLine("Password must be at least 8 characters and both entries must match.");
            return 1;
        }

        var target = await db.QuerySingleAsync<LoginInfo>("dbo.usp_GetLoginInfo", new { username }, CommandType.StoredProcedure);
        var admin = await db.QuerySingleAsync<LoginInfo>("dbo.usp_GetLoginInfo", new { username = actor }, CommandType.StoredProcedure);
        if (target is null || admin is null)
        {
            Console.Error.WriteLine($"User not found: {(target is null ? username : actor)}");
            return 1;
        }
        try
        {
            await db.ExecAsync("dbo.usp_SetPasswordHash", new
            {
                actor_user_id = admin.UserId,
                user_id = target.UserId,
                password_hash = PasswordHasher.Hash(password)
            });
        }
        catch (DbRuleException ex)
        {
            Console.Error.WriteLine(ex.Message);
            return 1;
        }
        Console.WriteLine($"Password set for {username}.");
        // Audit line (never the password or its hash). Running web sessions of this user end at their next
        // 60-second re-check, because the password stamp no longer matches.
        Console.WriteLine($"AUDIT password-set utc={DateTime.UtcNow:O} actor={actor} actor_user_id={admin.UserId} " +
                          $"target={username} target_user_id={target.UserId} os_user={Environment.UserName}");
        return 0;
    }

    private static string ReadPassword(string prompt)
    {
        Console.Write(prompt);
        if (Console.IsInputRedirected) return Console.ReadLine() ?? "";
        var sb = new StringBuilder();
        while (true)
        {
            var key = Console.ReadKey(intercept: true);
            if (key.Key == ConsoleKey.Enter) break;
            if (key.Key == ConsoleKey.Backspace) { if (sb.Length > 0) sb.Length--; continue; }
            if (!char.IsControl(key.KeyChar)) sb.Append(key.KeyChar);
        }
        Console.WriteLine();
        return sb.ToString();
    }
}
