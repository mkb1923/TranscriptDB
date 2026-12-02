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
if (args.Length > 0 && args[0] == "set-password")
    return await SetPasswordCommand.RunAsync(args);

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddHttpContextAccessor();   // Db sets the signed-in user's id as SESSION_CONTEXT (audit logging)
builder.Services.AddSingleton<Db>();
builder.Services.AddSingleton<IStringLocalizerFactory, JsonStringLocalizerFactory>();
builder.Services.AddLocalization();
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
app.UseStaticFiles();
app.UseRequestLocalization();
app.UseRouting();
app.UseAuthentication();
app.UseAuthorization();

app.MapControllerRoute("default", "{controller=Home}/{action=Index}/{id?}");

app.Run();
return 0;
