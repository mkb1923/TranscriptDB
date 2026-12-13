using Dapper;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

[Authorize(Roles = Roles.Administrator + "," + Roles.Student)]
public class PlansController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    [HttpGet]
    public async Task<IActionResult> Index(int? program, int? year, int[] picks)
    {
        var admin = program.HasValue;
        if (!User.IsInRole(admin ? Roles.Administrator : Roles.Student)) return Forbid();
        if (await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID('dbo.usp_ReadIntake','P') IS NULL THEN 0 ELSE 1 END") == 0)
            return View(new IntakeVm());
        var vm = await Db.MultiAsync("dbo.usp_ReadIntake", new { actor = Actor, program, year }, async g =>
        {
            var plan = await g.ReadFirstOrDefaultAsync<IntakeVm>();
            if (plan == null) return null;
            plan.Admin = admin;
            plan.Years = (await g.ReadAsync<int>()).AsList();
            plan.Pools = (await g.ReadAsync<PoolRow>()).AsList();
            plan.Items = (await g.ReadAsync<IntakeItem>()).AsList();
            return plan;
        });
        if (vm is null) return NotFound();
        if (admin && vm.PlanId.HasValue && !vm.PublishedAt.HasValue)
            vm.Courses = await Db.QueryAsync<Option>("""
                SELECT c.course_id AS id, CONCAT(c.course_code,' · ',c.course_name,' (',p.local_credits,' / ',p.ects,')') AS text
                FROM dbo.Courses c JOIN dbo.Catalog_Credits p ON p.course_id=c.course_id
                WHERE c.is_active=1 ORDER BY c.course_code
                """);
        if (!vm.Preview(picks)) Fail(L["InvalidPreview"]);
        return View(vm);
    }

    [HttpPost, Authorize(Roles = Roles.Administrator)]
    public async Task<IActionResult> Edit(int program, int year, string operation, int? pool,
        int? course, int? term, int? item, string? name, string? minimum)
    {
        if (!ModelState.IsValid || operation is not ("create" or "pool" or "add" or "remove" or "removePool" or "publish")
            || name?.Length > 100 || !TryDecimal(minimum, out var value)
            || (value.HasValue && (value <= 0 || value > 9999.9m || decimal.Round(value.Value, 1) != value)))
            Fail(L["InvalidInput"]);
        else if (await RunAsync(() => Db.ExecAsync("dbo.usp_EditIntake",
            new { actor = Actor, operation, program, year, pool, course, term, item, name, minimum = value }), "Saved"))
            return RedirectToAction(nameof(Index), new { program, year });
        return RedirectToAction(nameof(Index), new { program, year = operation == "create" ? (int?)null : year });
    }
}
