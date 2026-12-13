using System.Globalization;
using System.Text.Json;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Razor.Hosting;
using TranscriptWeb.Data;
using TranscriptWeb.Models;
using TranscriptWeb.Security;
using TranscriptWeb.Helpers;

int count = 0;
void Check(string name, bool condition)
{
    if (!condition) { Console.Error.WriteLine($"FAIL: {name}"); Environment.Exit(1); }
    Console.WriteLine($"PASS {++count}: {name}");
}

var views = new RazorCompiledItemLoader().LoadItems(typeof(CourseVm).Assembly).Select(x => x.Identifier).ToArray();
Check($"Razor view compilation ({views.Length})", views.Length >= 43 && views.Contains("/Views/Account/Login.cshtml"));
var json = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "i18n.json"));
var strings = JsonSerializer.Deserialize<Dictionary<string,Dictionary<string,string>>>(json)!;
Check($"TR and EN translations ({strings.Count})", strings.Count > 0 && strings.Values.All(x =>
    !string.IsNullOrWhiteSpace(x.GetValueOrDefault("tr")) && !string.IsNullOrWhiteSpace(x.GetValueOrDefault("en"))));
CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo("tr-TR");
Check("Turkish GPA display", Fmt.N(3.50m) == "3,50");
CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo("en-US");
Check("English GPA display", Fmt.N(3.50m) == "3.50");
Check("Missing GPA is not zero", Fmt.N((decimal?)null) == "\u2013");
var data = new CourseVm {
    Assessments = [new() {AssessmentId=1, MaxScore=50, WeightPercent=40}, new() {AssessmentId=2, MaxScore=100, WeightPercent=60}]
};
Check("Unmarked standing is unavailable", data.Standing(1) is null);
data.Scores.Add(new() {EnrollmentId=1, AssessmentId=1, Score=35});
Check("Score normalized by graded weights", data.Standing(1) == 70);
data.Scores.Add(new() {EnrollmentId=1, AssessmentId=2, Score=25});
Check("Weighted standing 70 x 40% and 25 x 60%", data.Standing(1) == 43);
Check("No score leakage between enrollments", data.Standing(2) == null);
data.Scores[1].Score = 0;
Check("Recorded zero contributes its weight", data.Standing(1) == 28);
Check("Closed to open is available", OfferingStatusRules.Targets("Closed",1).Contains("Open"));
Check("Finished cannot be reopened", OfferingStatusRules.Targets("Finished",1).Count == 0);
Check("Active section cannot return to planning", !OfferingStatusRules.Targets("Open",1).Contains("Planned"));
var sessions = new ServerSessionStore();
int id = 0;
foreach (var (role,controller) in new[] {("Student","Student"),("Instructor","Instructor"),("Registrar","Registrar"),("Administrator","Admin")})
{
    var info = new LoginInfo {UserId=++id, Username=role, Roles=role, StudentId=role=="Student"?1:null};
    var principal = UserClaims.Create(info);
    Check($"{role} routing", principal.HomeController() == controller);
    Check($"{role} student-record scope", principal.CanViewStudent(2) == (role=="Registrar"));
    var key = await sessions.StoreAsync(new AuthenticationTicket(principal,"test"));
    Check($"{role} session retained", (await sessions.RetrieveAsync(key))?.Principal.UserId() == id);
    info.Roles = "";
    Check($"{role} change detected", UserClaims.Differs(principal, info));
    sessions.RevokeUser(id);
    Check($"{role} session revoked", await sessions.RetrieveAsync(key) is null);
}
var intake = new IntakeVm();
for (int i = 1; i <= 6; i++)
    intake.Items.Add(new IntakeItem { ItemId = i, CourseId = i, PoolId = 1, Ects = 6 });
intake.Items.Add(new IntakeItem { ItemId = 7, CourseId = 1, PoolId = 2, Ects = 6 });
intake.Items.Add(new IntakeItem { ItemId = 8, CourseId = 8, Ects = 6 });
Check("Two of six alternatives satisfy 12 ECTS", intake.Preview([1, 2]) && intake.Total(1) == 12);
Check("Repeated selection counts once", intake.Preview([1, 1]) && intake.Total(1) == 6);
Check("Overlapping pool choice cannot count twice", !intake.Preview([1, 7]) && intake.Total(1) == 0);
Check("Required and foreign items cannot count", !intake.Preview([8]) && !intake.Preview([99]));
Check("Valid allocation across two groups", intake.Preview([2, 3, 7]) && intake.Total(1) == 12 && intake.Total(2) == 6);
Entry Attempt(int id,int credits,decimal points,string policy) => new(JsonSerializer.SerializeToElement(
    new {enrollment=id,course=id,credits,points,policy,included=1}));
Entry[] History(string policy) => [Attempt(1,3,0,policy),Attempt(2,50,3,policy),Attempt(3,40,2.5m,policy),Attempt(4,7,0,policy)];
var target=Forecast.Calculate(History("LATEST"),2.60m,0,[1]);
Check("250 points and 100 credits, 3-credit replacement", target is {Required:3.3333m,Band:"BA",Possible:true});
Check("ALL retains previous FF", Forecast.Calculate(History("ALL"),2.60m,0,[1]) is {Possible:false});
Check("BEST protects higher grades", Forecast.Calculate(History("BEST"),2.5m,0,[2]) is {Required:0});
Check("Zero credits rejected", Forecast.Calculate([],2.0m,0,[])==null);
Check("Foreign enrollment rejected", Forecast.Calculate(History("LATEST"),2.5m,0,[8])==null);
Check("First term", Forecast.Calculate([],3.0m,30,[]) is {Required:3.0m,Band:"BB"});
var audit = new RegistrarGraduation(new PortalVm([
    new Feed { Kind="members", Data="""[{"student":2,"id":10,"started":"2023-09-01"},{"student":2,"id":12,"started":"2026-09-01"},{"student":3,"id":13,"started":"2026-09-01"}]""" },
    new Feed { Kind="candidates", Data="""[{"member_id":12,"ects":240.0,"cgpa":4.00}]""" }
]));
Check("Use latest membership and academic totals",audit.For(2) is {MemberId:12,Eligible:true,Ects:240,Cgpa:4});
Check("Do not carry legacy totals onto an academic noncandidate",audit.For(3) is {Eligible:false,Ects:null,Cgpa:null});
Check("Preserve legacy-only students",audit.For(1)==null);
Check("Count mixed candidates only once",audit.CountEligible([1,2,3])==2);
Check("Unmigrated registrar count",new RegistrarGraduation(new PortalVm([])).CountEligible([1,2])==2);
Console.WriteLine($"{count} offline checks passed. No SQL, web host or browser was started.");
