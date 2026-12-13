using QuestPDF.Fluent;
using QuestPDF.Infrastructure;
using QuestPDF.Helpers;
using TranscriptWeb.Models;
using System.Globalization;

namespace TranscriptWeb.Services;

public static class PortalPdf
{
    public static byte[] Render(PortalVm vm,string kind,string? url)
    {
        QuestPDF.Settings.License=LicenseType.Community;
        var tr=CultureInfo.CurrentUICulture.TwoLetterISOLanguageName=="tr";
        string T(string a,string b)=>tr?a:b;
        var s=vm.First("record");
        var title=kind switch{
            "schedule"=>T("Ders programı","Class schedule"),"exams"=>T("Sınav programı","Exam schedule"),
            "certificate"=>T("Öğrenci belgesi","Enrollment certificate"),"official"=>T("Resmî transkript","Official transcript"),
            _=>T("Bilgi amaçlı transkript","Unofficial transcript")};
        return Document.Create(doc=>doc.Page(page=>{
            page.Size(PageSizes.A4);page.Margin(36);
            page.DefaultTextStyle(x=>x.FontSize(10).FontColor("#302015"));
            page.Header().PaddingBottom(14).Column(c=>{
                c.Item().Text(s["university"]+"   /   "+T("EĞİTİM AMAÇLI ÖRNEK","EDUCATIONAL DEMO")).Bold().FontColor("#985125");
                c.Item().Text(title).FontSize(20).Bold();
                c.Item().Text(s["faculty"]+"  ·  "+s["department"]+"  ·  "+s["program"]);
                c.Item().Text(s["number"]+"  "+s["student"]+"  /  "+s["intake"]+"  /  "+s["state"]+"  "+s.Display("ended"));
            });
            page.Content().Column(c=>{
                c.Spacing(8);
                if(kind=="certificate")
                    c.Item().Text(T("Yukarıda bilgileri yer alan öğrencinin program kaydı aktiftir.","The student named above is actively enrolled in this program.")+" "+DateTime.UtcNow.AddHours(3).ToString("dd.MM.yyyy"));
                else if(kind is "schedule" or "exams"){
                    foreach(var r in vm["schedule"].Where(r=>(r["exam_day"]!="")== (kind=="exams")))
                        c.Item().BorderBottom(0.5f).Padding(6).Text($"{r["code"]} / {r["section"]}   {r["kind"]}   {(kind=="exams"?r["exam_day"]:CultureInfo.CurrentCulture.DateTimeFormat.GetDayName((DayOfWeek)(r.Int("dow")%7)))}   {r["starts"]} – {r["ends"]}   {r["location"]}   {r["instructor"]}");
                }else{
                    c.Item().Text($"CGPA  {s.Display("cgpa")}      ECTS  {s.Display("ects")} / 240     {s["policy"]}").Bold();
                    foreach(var term in vm["trend"]){
                        c.Item().ShowEntire().Column(block=>{
                            block.Item().Background("#F3E6D7").Padding(5).Text($"{term["period"]}    GPA {term.Display("gpa")}    CGPA {term.Display("cgpa")}").Bold();
                            block.Item().Table(t=>{
                                t.ColumnsDefinition(d=>{d.RelativeColumn(5);for(int i=0;i<5;i++)d.RelativeColumn();});
                                foreach(var label in T("Ders/Kredi/AKTS/Deneme/Not/Puan","Course/Local/ECTS/Attempt/Grade/Points").Split('/'))t.Cell().Padding(3).Text(label).Bold();
                                foreach(var r in vm["courses"].Where(r=>r["period"]==term["period"])){
                                    t.Cell().Padding(3).Text(r["code"]+" "+r["title"]);
                                    foreach(var key in new[]{"credits","ects","attempt","letter","points"})t.Cell().Padding(3).Text(r.Display(key));
                                }
                            });
                        });
                    }
                    if(url!=null){
                        var issued=vm.First("issued");
                        c.Item().ShowEntire().Row(r=>{
                            r.ConstantItem(100).Svg(VerificationQr.Svg(url));
                            r.RelativeItem().AlignMiddle().Column(info=>{
                                info.Item().Text(issued.Display("issued")+"   /   "+issued["code"]).Bold();
                                info.Item().Text(url).FontSize(8);
                            });
                        });
                    }
                }
            });
            page.Footer().AlignRight().Text(t=>{t.CurrentPageNumber();t.Span(" / ");t.TotalPages();});
        })).GeneratePdf();
    }
}
