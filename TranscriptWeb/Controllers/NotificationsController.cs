using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;

namespace TranscriptWeb.Controllers;

/// <summary>Notifications of the signed-in user (every role). The procedures only ever touch the actor's own rows.</summary>
[Authorize]
public class NotificationsController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    public async Task<IActionResult> Index() =>
        View(await Db.ProcAsync<NotificationRow>("dbo.usp_GetNotifications", new { actor_user_id = Actor, top = 200 }));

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
