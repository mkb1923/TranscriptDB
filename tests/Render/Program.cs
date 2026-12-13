using System.Globalization;
using System.Security.Claims;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Abstractions;
using Microsoft.AspNetCore.Mvc.Razor;
using Microsoft.AspNetCore.Mvc.Rendering;
using Microsoft.AspNetCore.Mvc.ViewFeatures;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Controllers;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Services;

try {
var builder=WebApplication.CreateBuilder(new WebApplicationOptions{
    ContentRootPath=Path.GetFullPath("../../TranscriptWeb"), Args=args});
builder.Logging.ClearProviders();
builder.Services.AddDataProtection().UseEphemeralDataProtectionProvider();
builder.Services.AddSingleton<IStringLocalizerFactory,JsonStringLocalizerFactory>();
builder.Services.AddLocalization();
builder.Services.AddControllersWithViews().AddApplicationPart(typeof(PortalController).Assembly);
await using var app=builder.Build();
app.UseRouting();
// Register endpoint data sources without starting a listener.
#pragma warning disable ASP0014
app.UseEndpoints(routes=>routes.MapControllerRoute("default","{controller=Home}/{action=Index}/{id?}"));
#pragma warning restore ASP0014
var feed=new List<Feed>();
void Add(string key,params object[] rows)=>feed.Add(new Feed{Kind=key,Data=JsonSerializer.Serialize(rows)});
Add("record",new {university="Demo University",student="Test User",number="NV100001",state="Active",intake=2023,program="Design",ects=6,cgpa=3.50,
    courses=new[]{new{code="N101",title="Studio",period="2026 Fall",points=3.0,letter="BB",enrollment=1,course=1,credits=3,ects=6,included=1,policy="LATEST"}},
    trend=new[]{new{period="2026 Fall",gpa=3.0,cgpa=3.0}}});
Add("scope",new {id=1,mine=true,advisor=1,ceiling_ects=30});
Add("members",new {id=1,label="Student <unsafe>",state="Active",advisor="Tutor"});
Add("sections",new {id=1,label="Studio",state="Open"});
Add("config",new {id=1,published="2026-01-01T00:00:00"});
Add("components",new {id=1,title="Final",maximum=100,weight=100});
Add("roster",new {id=1,label="Test",state="Registered"});
Add("baskets",new {id=1,state="Draft",load_ects=12});
Add("items",new {basket=1,section_id=1,code="N101"});
Add("options",new {section_id=1,code="N102",eligibility="OK"});
Add("documents",new {id=1,member_id=1});
Add("issued",new {issued="2026-01-01T10:00:00",code="DEAD"});
var vm=new PortalVm(feed){Component=1};
// Reference matrix computed independently with qrcode-terminal, version 5-L, mask 0.
var matrix=VerificationQr.Encode("http://localhost:5080/Home/Verify?code=0123456789ABCDEF0123456789ABCDEF");
var bits=Enumerable.Range(0,37*37).Select(i=>(byte)(matrix[i%37,i/37]?'1':'0')).ToArray();
if(Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bits)) !=
    "776AFF7EC9FA6DFD263BE18812DC3054BC4487861DC073D266EF568EDE9BC1A6")
    throw new Exception("Verification QR does not match independent reference");
Console.WriteLine("PASS independent QR matrix comparison");
var count=0;
foreach(var culture in new[]{"tr-TR","en-US"})
{
    CultureInfo.CurrentCulture=CultureInfo.CurrentUICulture=CultureInfo.GetCultureInfo(culture);
    foreach(var tab in new[]{"overview","record","basket","progress","registry","calendar","teaching","scores","attendance","documents"})
    {
        using var scope=app.Services.CreateScope();
        var services=scope.ServiceProvider;
        var http=new DefaultHttpContext{RequestServices=services};
        http.SetEndpoint(new Endpoint(null,new EndpointMetadataCollection(),"Test"));
        http.Request.Host=new HostString("localhost");
        http.User=new ClaimsPrincipal(new ClaimsIdentity(new[]{new Claim(ClaimTypes.NameIdentifier,"1"),new Claim(ClaimTypes.Name,"tester")}
          .Concat(new[]{"Student","Instructor","Registrar","Administrator"}.Select(role=>new Claim(ClaimTypes.Role,role))),"test"));
        var route=new RouteData();
        route.Values["controller"]="Portal"; route.Values["action"]="Index";
        http.Request.RouteValues=route.Values;
        var ctx=new ActionContext(http,route,new ActionDescriptor());
        var view=services.GetRequiredService<IRazorViewEngine>().GetView(null,"/Views/Portal/Index.cshtml",false).View;
        var data=new ViewDataDictionary<PortalVm>(services.GetRequiredService<Microsoft.AspNetCore.Mvc.ModelBinding.IModelMetadataProvider>(),ctx.ModelState){Model=vm};
        vm.Tab=tab;
        using var output=new StringWriter();
        await view!.RenderAsync(new ViewContext(ctx,view,data,new TempDataDictionary(http,services.GetRequiredService<ITempDataProvider>()),output,new HtmlHelperOptions()));
        var html=output.ToString();
        if (html.Contains("method=\"post\"") && !html.Contains("/Portal/Apply")) throw new Exception("Missing form route "+tab+" "+System.Text.RegularExpressions.Regex.Match(html,"<form[^>]*>").Value);
        if(html.Contains("Obs_")||html.Contains("<unsafe>")||!html.Contains("class=\"obs\"")||
            (html.Contains("method=\"post\"")&&!html.Contains("__RequestVerificationToken"))) throw new Exception(tab);
        count++;
    }
    foreach (var action in new[]{"Graduation","Students"})
    {
        using var scope=app.Services.CreateScope();
        var services=scope.ServiceProvider;
        var http=new DefaultHttpContext{RequestServices=services};
        http.Request.Host=new HostString("localhost");
        http.SetEndpoint(new Endpoint(null,new EndpointMetadataCollection(),"Test"));
        var route=new RouteData();
        route.Values["controller"]="Registrar"; route.Values["action"]=action;
        http.Request.RouteValues=route.Values;
        var ctx=new ActionContext(http,route,new ActionDescriptor());
        var view=services.GetRequiredService<IRazorViewEngine>().GetView(null,$"/Views/Registrar/{action}.cshtml",false).View!;
        var data=new ViewDataDictionary(services.GetRequiredService<Microsoft.AspNetCore.Mvc.ModelBinding.IModelMetadataProvider>(),ctx.ModelState);
        data["Review"]=new RegistrarGraduation(new PortalVm([
            new Feed{Kind="members",Data="""[{"id":12,"student":2},{"id":13,"student":3}]"""},
            new Feed{Kind="candidates",Data="""[{"member_id":12,"cgpa":4.0,"ects":240}]"""}]));
        data["Semesters"]=new List<Option>();
        data["Programs"]=new List<string>();
        if(action=="Graduation") data.Model=new List<GraduationAudit>{
            new(){StudentId=1,StudentNumber="OLD1",MeetsRequirements=true,CompletedCredits=180,RequiredCredits=180},
            new(){StudentId=2,StudentNumber="NV100002",CompletedCredits=999},
            new(){StudentId=3,StudentNumber="NV100003",CompletedCredits=999,MeetsRequirements=true}};
        else data.Model=new List<StudentListRow>{
            new(){StudentId=2,StudentNumber="NV100002",CompletedCredits=999,AcademicStatus="Active"},
            new(){StudentId=3,StudentNumber="NV100003",CompletedCredits=999,AcademicStatus="Active"}};
        using var output=new StringWriter();
        await view.RenderAsync(new ViewContext(ctx,view,data,new TempDataDictionary(http,services.GetRequiredService<ITempDataProvider>()),output,new HtmlHelperOptions()));
        var html=output.ToString();
        if(!html.Contains("240") || html.Contains("999") || !html.Contains("mid=13") ||
           (action=="Graduation" && (!html.Contains("#candidate-12") || !html.Contains("/Registrar/Graduate/1") ||
           html.Contains("/Registrar/Graduate/2") || html.Contains("/Registrar/Graduate/3"))))
            throw new Exception("Registrar source mismatch "+action);
        count++;
    }
    foreach(var kind in new[]{"record","official","certificate","schedule","exams"}){
        var pdf=PortalPdf.Render(vm,kind,kind=="official"?"http://localhost:5080/Home/Verify?code=0123456789ABCDEF0123456789ABCDEF":null);
        if (pdf.Length<500 || !pdf.AsSpan().StartsWith("%PDF-"u8)) throw new Exception(kind);
        count++;
    }
}
Console.WriteLine($"PASS {count} bilingual render and PDF checks");
return 0;
} catch(Exception ex) { Console.Error.WriteLine(ex); return 1; }
