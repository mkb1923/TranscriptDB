using System.Text.Json;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Services;

namespace TranscriptWeb.Controllers;

[Authorize]
public class PortalController(Db db, IStringLocalizer<SharedResource> l) : AppController(db,l)
{
    public async Task<IActionResult> Index(int? mid,int? section,string? tab,int session=0,int component=0,bool makeup=false,
        string? target=null,string? incoming=null,int[]? repeats=null)
    {
        try
        {
            var vm=await LoadPortal(mid,section);
            vm.Tab=tab??"overview";
            vm.Session=session;
            vm.Component=component;
            vm.Makeup=makeup;
            if(vm.Mine && target!=null)
            {
                if(TryDecimal(target,out var g) && g.HasValue && TryDecimal(incoming,out var credits))
                    vm.Projection=Forecast.Calculate(vm["courses"],g.Value,credits??0,repeats??[]);
                if(vm.Projection==null) Fail(L["InvalidInput"]);
            }
            return View(vm);
        }
        catch(DbRuleException ex) when(ex.Number==51200) { return Forbid(); }
    }

    [HttpPost]
    public async Task<IActionResult> Apply(string op,IFormCollection form,int? backMember,int? backSection,string? tab)
    {
        var args=new Dictionary<string,object>();
        var values=new Dictionary<string,string>();
        bool valid=ModelState.IsValid && !string.IsNullOrWhiteSpace(op) && op.Length<=30;
        foreach(var (key,raw) in form)
        {
            if(key is "__RequestVerificationToken" or "op" or "backMember" or "backSection" or "tab") continue;
            var value=raw.ToString().Trim();
            if(value.Length==0) continue;
            if(raw.Count!=1 || value.Length>300) valid=false;
            if(key.StartsWith("row-") && int.TryParse(key[4..],out var id))
                values[id.ToString()]=value.Replace(',','.');
            else args[key]=value;
        }
        args["values"]=values;
        // Return and reject always need a real reason; whitespace-only text was trimmed away above.
        if(valid && op is ("return" or "reject") && !args.ContainsKey("reason")) Fail(L["Err51210"]);
        else if(!valid) Fail(L["InvalidInput"]);
        else
        {
            try
            {
                await Db.ExecAsync("obs.ApplyChange",new {actor=Actor,op,j=JsonSerializer.Serialize(args)});
                Success("Saved");
            }
            catch(DbRuleException ex)
            {
                if(ex.Number==51200) return Forbid();
                Fail(Describe(ex));
            }
        }
        return RedirectToAction(nameof(Index),new {mid=backMember,section=backSection,tab,
            session=op=="attendance"?form["id"].ToString():null,
            component=form["component"].ToString(),makeup=form["makeup"].ToString()=="1"});
    }

    [HttpGet]
    public async Task<IActionResult> Download(string kind,int? mid,int? doc)
    {
        if(kind is not ("record" or "official" or "schedule" or "exams" or "certificate") ||
            (kind=="official")!=doc.HasValue) return BadRequest();
        try
        {
            var vm=await LoadPortal(mid,null,doc);
            if(!doc.HasValue && !vm.Mine) return Forbid();
            if(kind=="certificate" && vm.First("record")["state"]!="Active") return Forbid();
            var code=vm.First("issued")["code"];
            var url=code=="" ? null : Url.Action("Verify","Home",new {code},Request.Scheme);
            return File(PortalPdf.Render(vm,kind,url), "application/pdf", $"OBS-{kind}.pdf");
        }
        catch(DbRuleException ex) when(ex.Number==51200) { return Forbid(); }
    }
}
