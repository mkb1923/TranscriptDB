using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>Course catalogue and prerequisites (dbo.fn_PrerequisiteChain, dbo.fn_PassedCourses). Read-only, any signed-in user.</summary>
[Authorize]
public class CoursesController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    public async Task<IActionResult> Index()
    {
        var sid = User.StudentId();
        return View(new CourseCatalogViewModel
        {
            StudentId = sid,
            Courses = await Db.QueryAsync<CourseRow>("""
                SELECT c.course_id, c.department_id, d.department_code, c.course_code, c.course_name, c.credits, c.is_active,
                       (SELECT STRING_AGG(pc.course_code, ', ') FROM dbo.Course_Prerequisites cp
                          JOIN dbo.Courses pc ON pc.course_id = cp.prerequisite_course_id WHERE cp.course_id = c.course_id) AS prerequisites,
                       CASE WHEN @sid IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@sid) p WHERE p.course_id = c.course_id)
                            THEN 1 ELSE 0 END AS passed
                FROM dbo.Courses c JOIN dbo.Departments d ON d.department_id = c.department_id
                ORDER BY c.course_code
                """, new { sid })
        });
    }

    public async Task<IActionResult> Details(int id)
    {
        var sid = User.StudentId();
        var course = await Db.QuerySingleAsync<CourseRow>("""
            SELECT c.course_id, c.department_id, d.department_code, c.course_code, c.course_name, c.credits, c.is_active,
                   CASE WHEN @sid IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@sid) p WHERE p.course_id = c.course_id)
                        THEN 1 ELSE 0 END AS passed
            FROM dbo.Courses c JOIN dbo.Departments d ON d.department_id = c.department_id WHERE c.course_id = @id
            """, new { id, sid });
        if (course is null) return NotFound();
        return View(new CourseDetailViewModel
        {
            Course = course,
            ShowPassed = sid is not null,
            Chain = await Db.QueryAsync<PrerequisiteRow>("""
                SELECT ch.course_id, ch.course_code, ch.course_name, ch.depth,
                       CASE WHEN @sid IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@sid) p WHERE p.course_id = ch.course_id)
                            THEN 1 ELSE 0 END AS passed
                FROM dbo.fn_PrerequisiteChain(@id) ch ORDER BY ch.depth, ch.course_code
                """, new { id, sid }),
            Offerings = await Db.QueryAsync<OfferingRow>("""
                SELECT o.offering_id, o.section_code, y.year_label, sm.term_name, o.offering_status, o.capacity,
                       d.class_average, d.graded_students, d.difficulty
                FROM dbo.Course_Offerings o
                JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
                JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
                JOIN dbo.vw_OfferingDifficulty d ON d.offering_id = o.offering_id
                WHERE o.course_id = @id ORDER BY sm.start_date DESC, o.section_code
                """, new { id })
        });
    }
}
