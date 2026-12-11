using System.Globalization;
using Microsoft.Extensions.Localization;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;

namespace TranscriptWeb.Services;

/// <summary>Transcript as PDF (QuestPDF, Community licence). Unofficial for students; official with a verification
/// code when the Registrar has issued it. All values come from usp_GetTranscript.</summary>
public sealed class TranscriptPdf(IStringLocalizer<SharedResource> l)
{
    private static readonly string Ink = "#2B1E16", Copper = "#B0612E", Muted = "#7A6656", Line = "#E4D8C8", Paper = "#FBF7F0";

    static TranscriptPdf() => QuestPDF.Settings.License = LicenseType.Community;

    public byte[] Render(TranscriptVm vm, string? verifyUrl = null)
    {
        var c = CultureInfo.CurrentCulture;
        string N(decimal? v, int p = 2) => v is null ? "–" : v.Value.ToString("N" + p, c);
        var s = vm.Student;
        return Document.Create(doc => doc.Page(page =>
        {
            page.Size(PageSizes.A4);
            page.Margin(36);
            page.PageColor(Colors.White);
            page.DefaultTextStyle(t => t.FontSize(9).FontColor(Ink));
            page.Header().Column(col =>
            {
                col.Item().Row(r =>
                {
                    r.RelativeItem().Column(h =>
                    {
                        h.Item().Text("TranscriptDB University").FontSize(16).Bold().FontColor(Ink);
                        h.Item().Text(vm.Official ? l["OfficialTranscript"].Value : l["UnofficialTranscript"].Value).FontSize(11).FontColor(Copper).SemiBold();
                    });
                    r.ConstantItem(170).AlignRight().Column(h =>
                    {
                        // the official document carries only its (frozen) issue date, so one code always yields the same content
                        if (!vm.Official) h.Item().AlignRight().Text($"{l["PrintedOn"].Value}: {DateTime.Now.ToString("d", c)}").FontColor(Muted);
                        if (vm.Official && vm.VerificationCode is not null)
                        {
                            h.Item().AlignRight().Text($"{l["VerificationCode"].Value}: {vm.VerificationCode}").Bold();
                            if (vm.IssuedAt is not null) h.Item().AlignRight().Text($"{l["IssuedAt"].Value}: {vm.IssuedAt.Value.ToLocalTime().ToString("d", c)}").FontColor(Muted);
                        }
                    });
                });
                col.Item().PaddingVertical(8).LineHorizontal(1.5f).LineColor(Copper);
                col.Item().Background(Paper).Padding(8).Row(r =>
                {
                    void Field(string label, string? value) => r.RelativeItem().Column(f =>
                    {
                        f.Item().Text(label).FontSize(7).FontColor(Muted);
                        f.Item().Text(value ?? "–").SemiBold();
                    });
                    Field(l["Student"].Value, s.FullName);
                    Field(l["StudentNumber"].Value, s.StudentNumber);
                    Field(l["Program"].Value, s.ProgramName);
                    Field(l["Status"].Value, l["St_" + s.AcademicStatus].Value);
                    Field(l["Admission"].Value, Helpers.Fmt.SemLabel(s.AdmissionTerm, l));
                });
                col.Item().Height(8);
            });
            page.Content().Column(col =>
            {
                var bySem = vm.Courses.GroupBy(x => (x.YearLabel, x.TermName)).ToList();
                foreach (var sem in bySem)
                {
                    var st = vm.Semesters.FirstOrDefault(x => x.YearLabel == sem.Key.YearLabel && x.TermName == sem.Key.TermName);
                    col.Item().PaddingTop(6).Row(r =>
                    {
                        r.RelativeItem().Text($"{sem.Key.YearLabel} {l["Term_" + sem.Key.TermName].Value}").Bold().FontSize(10).FontColor(Copper);
                        r.ConstantItem(220).AlignRight().Text($"{l["Credits"].Value}: {N(st?.Credits, 1)}   {l["Average"].Value}: {N(st?.SemesterAverage)}   {l["Gpa"].Value}: {N(st?.SemesterGpa)}").FontColor(Muted);
                    });
                    col.Item().Table(t =>
                    {
                        t.ColumnsDefinition(cd => { cd.ConstantColumn(62); cd.RelativeColumn(); cd.ConstantColumn(40); cd.ConstantColumn(44); cd.ConstantColumn(44); cd.ConstantColumn(40); cd.ConstantColumn(64); });
                        t.Header(h =>
                        {
                            foreach (var head in new[] { "Code", "Course", "Credits", "Attempt", "Score", "Grade", "Status" })
                                h.Cell().BorderBottom(0.8f).BorderColor(Line).PaddingVertical(3).Text(l[head].Value).FontSize(7.5f).FontColor(Muted);
                        });
                        foreach (var x in sem)
                        {
                            void Cell(string v, bool bold = false) { var tx = t.Cell().BorderBottom(0.4f).BorderColor(Line).PaddingVertical(3).Text(v); if (bold) tx.Bold(); }
                            Cell(x.CourseCode, true); Cell(x.CourseName); Cell(N(x.CreditsAtOffering, 1)); Cell(x.AttemptNumber.ToString(c));
                            Cell(N(x.FinalScore)); Cell(x.LetterGrade ?? "–", true); Cell(l["En_" + x.EnrollmentStatus].Value);
                        }
                    });
                }
                if (vm.Courses.Count == 0) col.Item().PaddingTop(20).Text(l["NoCoursesYet"].Value).FontColor(Muted);
                col.Item().PaddingTop(14).Background(Paper).Padding(10).Row(r =>
                {
                    void Big(string label, string value) => r.RelativeItem().Column(f => { f.Item().Text(label).FontSize(7).FontColor(Muted); f.Item().Text(value).FontSize(14).Bold().FontColor(Ink); });
                    Big(l["Cgpa"].Value, N(vm.Cumulative?.CumulativeGpa));
                    Big(l["CountedCredits"].Value, N(vm.Cumulative?.CountedCredits, 1));
                    Big(l["CompletedCredits"].Value, $"{N(vm.Graduation?.CompletedCredits, 1)} / {N(s.RequiredCredits, 0)}");
                    Big(l["RepeatPolicy"].Value, vm.Cumulative?.RepeatPolicy ?? "–");
                });
                if (vm.Official && verifyUrl is not null)
                    col.Item().PaddingTop(10).Text($"{l["VerifyAt"].Value}: {verifyUrl}").FontSize(8).FontColor(Muted);
            });
            page.Footer().Row(r =>
            {
                r.RelativeItem().Text(vm.Official ? l["OfficialFooter"].Value : l["UnofficialFooter"].Value).FontSize(7).FontColor(Muted);
                r.ConstantItem(60).AlignRight().Text(t => { t.CurrentPageNumber().FontSize(7); t.Span(" / ").FontSize(7); t.TotalPages().FontSize(7); });
            });
        })).GeneratePdf();
    }
}
