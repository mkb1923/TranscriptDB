using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>Notifications of the signed-in user (every role). The procedures only ever touch the actor's own rows.</summary>
[Authorize]
public class NotificationsController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    private const string Publishers = Roles.Administrator + "," + Roles.Instructor;

    public async Task<IActionResult> Index()
    {
        // Keep the v2 inbox usable during the upgrade and recovery rehearsal.
        if ((User.IsInRole(Roles.Administrator) || User.IsInRole(Roles.Instructor)) &&
            await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID(N'dbo.usp_AnnouncementAudience',N'P') IS NULL THEN 0 ELSE 1 END") == 1)
        {
            var audiences = await Db.ProcAsync<Option>("dbo.usp_AnnouncementAudience", new { actor_user_id = Actor });
            if (User.IsInRole(Roles.Administrator))
                audiences.Insert(0, new Option { Id = 0, Text = L["UniversityAudience"].Value });
            ViewBag.Audiences = audiences;
        }
        return View(await Db.ProcAsync<NotificationRow>("dbo.usp_GetNotifications", new { actor_user_id = Actor, top = 200 }));
    }

    [HttpPost, Authorize(Roles = Publishers)]
    public async Task<IActionResult> Publish(Guid requestKey, int? audience, string? body)
    {
        body = body?.Trim();
        if (!ModelState.IsValid || requestKey == Guid.Empty || audience is null or < 0 ||
            string.IsNullOrWhiteSpace(body) || body.Length > 150)
            Fail(L["InvalidInput"].Value);
        else if (audience == 0 ? !User.IsInRole(Roles.Administrator) : !User.IsInRole(Roles.Instructor))
            return Forbid();
        else
            await RunAsync(() => Db.ExecAsync("dbo.usp_PublishAnnouncement", new
            {
                actor_user_id = Actor, request_key = requestKey, offering_id = audience == 0 ? null : audience, body
            }), "NoticeSent");
        return RedirectToAction(nameof(Index));
    }

    [HttpPost]
    public async Task<IActionResult> Read(long? id, string? returnUrl)
    {
        await Db.ExecAsync("dbo.usp_MarkNotificationsRead", new { actor_user_id = Actor, notification_id = id });
        return Url.IsLocalUrl(returnUrl) ? LocalRedirect(returnUrl!) : RedirectToAction(nameof(Index));
    }
}

/// <summary>Unread counter in the top bar.</summary>
public class UnreadBadgeViewComponent(Db db) : ViewComponent
{
    public async Task<IViewComponentResult> InvokeAsync()
    {
        if (!int.TryParse(UserClaimsPrincipal.FindFirst(System.Security.Claims.ClaimTypes.NameIdentifier)?.Value, out var id))
            return Content("");
        var n = await db.QuerySingleAsync<int>("dbo.usp_CountUnreadNotifications", new { actor_user_id = id }, System.Data.CommandType.StoredProcedure);
        return View(n);
    }
}
