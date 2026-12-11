using System.Globalization;
using Dapper;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Localization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Security;
using TranscriptWeb.Tools;

DefaultTypeMap.MatchNamesWithUnderscores = true;   // user_id -> UserId

// Maintenance command (writes Users.password_hash through usp_SetPasswordHash):
//   dotnet run -- set-password <username> [--actor admin]
//   dotnet run -- seed-demo-passwords      (installer: sets every account that still has the demo placeholder)
if (args.Length > 0 && args[0] == "set-password")
    return await SetPasswordCommand.RunAsync(args);
if (args.Length > 0 && args[0] == "seed-demo-passwords")
    return await SetPasswordCommand.SeedDemoAsync();

var builder = WebApplication.CreateBuilder(args);
// appsettings.Local.json is written by setup.ps1 (SQL Server instance, demo flag); environment variables still win
builder.Configuration.AddJsonFile(Path.Combine(AppContext.BaseDirectory, "appsettings.Local.json"), optional: true)
    .AddEnvironmentVariables();

builder.Services.AddHttpContextAccessor();   // Db sets the signed-in user's id as SESSION_CONTEXT (audit logging)
builder.Services.AddSingleton<Db>();
builder.Services.AddScoped<TranscriptWeb.Services.TranscriptPdf>();
builder.Services.AddSingleton<IStringLocalizerFactory, JsonStringLocalizerFactory>();
builder.Services.AddLocalization();
// emit Turkish characters as-is instead of &#x...; entities (Razor still HTML-encodes markup characters)
builder.Services.Configure<Microsoft.Extensions.WebEncoders.WebEncoderOptions>(o =>
    o.TextEncoderSettings = new System.Text.Encodings.Web.TextEncoderSettings(System.Text.Unicode.UnicodeRanges.All));
builder.Services.AddControllersWithViews(o => o.Filters.Add(new AutoValidateAntiforgeryTokenAttribute()))
    .AddViewLocalization();

builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme)
    .AddCookie(o =>
    {
        o.LoginPath = "/Account/Login";
        o.AccessDeniedPath = "/Account/Denied";
        o.Cookie.Name = "TranscriptWeb.Auth";
        o.Cookie.HttpOnly = true;
        o.Cookie.SameSite = SameSiteMode.Lax;
        o.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
        o.ExpireTimeSpan = TimeSpan.FromHours(2);
        o.SlidingExpiration = true;
        // Re-check account status, password and roles in the database (Auth:RevalidateSeconds, default 60).
        o.Events.OnValidatePrincipal = CookieRevalidation.ValidateAsync;
    });
// Server-side sessions: logout / restart / revocation invalidate cookies, including copied ones.
builder.Services.AddSingleton<ServerSessionStore>();
builder.Services.AddSingleton<Microsoft.Extensions.Options.IPostConfigureOptions<CookieAuthenticationOptions>, SessionStoreSetup>();
builder.Services.AddAuthorization();

var cultures = new[] { new CultureInfo("tr-TR"), new CultureInfo("en-US") };
builder.Services.Configure<RequestLocalizationOptions>(o =>
{
    o.DefaultRequestCulture = new RequestCulture("tr-TR");
    o.SupportedCultures = cultures;
    o.SupportedUICultures = cultures;
    o.RequestCultureProviders = [new CookieRequestCultureProvider(), new AcceptLanguageHeaderRequestCultureProvider()];
});

var app = builder.Build();

// Refuse to run with sysadmin / db_owner rights (Database:RequireRestrictedUser, default true).
if (app.Configuration.GetValue("Database:RequireRestrictedUser", true))
{
    var dbUser = await app.Services.GetRequiredService<Db>().VerifyRestrictedAsync();
    app.Logger.LogInformation("Database identity: {User} (restricted)", dbUser);
}

// Generic error page in every environment (the exception is logged, never shown). The developer page with stack
// trace and SQL text appears only when ShowDetailedErrors=true is set explicitly in a Development environment.
if (!(app.Environment.IsDevelopment() && app.Configuration.GetValue("ShowDetailedErrors", false)))
    app.UseExceptionHandler("/Home/Error");
if (!app.Environment.IsDevelopment())
    app.UseHsts();
app.UseStatusCodePagesWithReExecute("/Home/Status/{0}");
// Security headers on every response (no framing, no MIME sniffing, strict referrer, same-origin resources only).
app.Use(async (ctx, next) =>
{
    var h = ctx.Response.Headers;
    h["X-Content-Type-Options"] = "nosniff";
    h["X-Frame-Options"] = "DENY";
    h["Referrer-Policy"] = "strict-origin-when-cross-origin";
    h["Content-Security-Policy"] = "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; script-src 'self'; font-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'self'";
    await next();
});
app.UseStaticFiles();
app.UseRequestLocalization();
app.UseRouting();
app.UseAuthentication();
app.UseAuthorization();

app.MapControllerRoute("default", "{controller=Home}/{action=Index}/{id?}");

app.Run();
return 0;
