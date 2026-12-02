using System.Collections.Concurrent;
using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;

namespace TranscriptWeb.Security;

/// <summary>
/// Server-side session store for the auth cookie (CookieAuthenticationOptions.SessionStore). The cookie then carries only
/// a random session key; the ticket (user, roles, expiry) stays in this process's memory. Consequences:
///   * Logout removes the entry, so a copied cookie stops working immediately.
///   * An application restart empties the store, so every older cookie is invalid.
///   * <see cref="RevokeUser"/> ends all sessions of one user (account locked/closed, password reset or changed).
/// Single-server by design (the app runs as one process); for several servers this would move to a shared cache.
/// </summary>
public sealed class ServerSessionStore : ITicketStore
{
    private sealed record Entry(AuthenticationTicket Ticket, int? UserId, DateTimeOffset ExpiresUtc);

    private static readonly TimeSpan FallbackLifetime = TimeSpan.FromHours(2);
    private static readonly TimeSpan SweepEvery = TimeSpan.FromMinutes(5);

    private readonly ConcurrentDictionary<string, Entry> _sessions = new(StringComparer.Ordinal);
    private DateTimeOffset _nextSweep = DateTimeOffset.UtcNow + SweepEvery;

    public int Count => _sessions.Count;

    public Task<string> StoreAsync(AuthenticationTicket ticket)
    {
        Sweep();
        var key = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));   // 256-bit, unguessable
        _sessions[key] = Create(ticket);
        return Task.FromResult(key);
    }

    public Task RenewAsync(string key, AuthenticationTicket ticket)
    {
        // Only renew a session that still exists: a revoked/logged-out key must not come back to life.
        if (_sessions.ContainsKey(key)) _sessions[key] = Create(ticket);
        return Task.CompletedTask;
    }

    public Task<AuthenticationTicket?> RetrieveAsync(string key)
    {
        if (_sessions.TryGetValue(key, out var e))
        {
            if (e.ExpiresUtc > DateTimeOffset.UtcNow) return Task.FromResult<AuthenticationTicket?>(e.Ticket);
            _sessions.TryRemove(key, out _);
        }
        return Task.FromResult<AuthenticationTicket?>(null);
    }

    public Task RemoveAsync(string key)
    {
        _sessions.TryRemove(key, out _);
        return Task.CompletedTask;
    }

    /// <summary>Ends every session of the user. Returns how many were removed.</summary>
    public int RevokeUser(int userId)
    {
        var n = 0;
        foreach (var (key, e) in _sessions)
            if (e.UserId == userId && _sessions.TryRemove(key, out _)) n++;
        return n;
    }

    private static Entry Create(AuthenticationTicket ticket)
    {
        var uid = int.TryParse(ticket.Principal.FindFirstValue(ClaimTypes.NameIdentifier), out var id) ? id : (int?)null;
        var expires = ticket.Properties.ExpiresUtc ?? DateTimeOffset.UtcNow + FallbackLifetime;
        return new Entry(ticket, uid, expires);
    }

    private void Sweep()
    {
        var now = DateTimeOffset.UtcNow;
        if (now < _nextSweep) return;
        _nextSweep = now + SweepEvery;
        foreach (var (key, e) in _sessions)
            if (e.ExpiresUtc <= now) _sessions.TryRemove(key, out _);
    }
}

/// <summary>Wires the singleton store into the cookie options (the options are built before the container exists).</summary>
public sealed class SessionStoreSetup(ServerSessionStore store) : Microsoft.Extensions.Options.IPostConfigureOptions<CookieAuthenticationOptions>
{
    public void PostConfigure(string? name, CookieAuthenticationOptions options) => options.SessionStore = store;
}
