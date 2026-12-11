// CGPA simulator: client-side projection with the same formula as dbo.usp_TargetGpa (counted credits / quality points
// under the configured repeat policy). "Verify on server" asks the database for the authoritative numbers.
(function () {
  const root = document.getElementById("sim");
  if (!root) return;
  const d = JSON.parse(document.getElementById("sim-data").textContent);
  const $ = id => document.getElementById(id);
  const nf = new Intl.NumberFormat(document.documentElement.lang || undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const fmt = v => nf.format(Math.round(v * 100) / 100);
  const C0 = +d.credits, P0 = +d.points;

  // Applies a retake of a counted attempt (old grade point, credits) under the repeat policy.
  function applyRepeat(st, cr, oldGp, newGp) {
    if (d.policy === "ALL") { st.C += cr; st.P += cr * newGp; }
    else if (d.policy === "BEST") { if (newGp > oldGp) st.P += cr * (newGp - oldGp); }
    else { st.P += cr * (newGp - oldGp); } // LATEST replaces
  }

  function state() {
    const st = { C: C0, P: P0, incoming: 0, repeats: [] };
    root.querySelectorAll("[data-sim-course]").forEach(s => {
      const cr = +s.dataset.cr, rep = s.dataset.rep;
      if (rep) { st.repeats.push(rep); } else { st.incoming += cr; }
      if (s.value === "") return;
      const gp = +s.value;
      if (rep) {
        const r = d.repeat.find(x => String(x.id) === rep);
        applyRepeat(st, cr, r ? +r.gp : 0, gp);
      } else { st.C += cr; st.P += cr * gp; }
    });
    root.querySelectorAll("[data-sim-repeat]").forEach(s => {
      if (s.value === "") return;
      st.repeats.push(s.dataset.simRepeat);
      applyRepeat(st, +s.dataset.cr, +s.dataset.old, +s.value);
    });
    const fc = +$("fx-cr").value, fg = +$("fx-gp").value;
    st.C += fc; st.P += fc * fg; st.incoming += fc;
    return st;
  }

  function render() {
    $("fx-cr-v").textContent = $("fx-cr").value;
    $("fx-gp-v").textContent = fmt(+$("fx-gp").value);
    $("tg-v").textContent = fmt(+$("tg").value);
    const st = state();
    const cg = st.C > 0 ? st.P / st.C : 0, cur = C0 > 0 ? P0 / C0 : 0, diff = cg - cur;
    $("sim-proj").textContent = st.C > 0 ? fmt(cg) : "–";
    $("sim-delta").textContent = (diff >= 0 ? "▲ +" : "▼ ") + fmt(diff);
    $("sim-bar").style.width = Math.min(100, cg / 4 * 100) + "%";
    $("sim-cr").textContent = Math.round(st.C);

    // target: required GPA over the remaining incoming credits (current courses + future), retakes counted as incoming
    const target = +$("tg").value;
    const repCr = st.repeats.reduce((a, id) => { const r = d.repeat.find(x => String(x.id) === String(id)); return a + (r ? +r.cr : 0); }, 0);
    const N = st.incoming + repCr;
    let removedC = 0, removedP = 0;
    if (d.policy === "LATEST") st.repeats.forEach(id => { const r = d.repeat.find(x => String(x.id) === String(id)); if (r) { removedC += +r.cr; removedP += +r.cr * +r.gp; } });
    const out = $("tg-out");
    if (N <= 0) { out.textContent = cur >= target ? d.fz["Target already met"] : d.fz["Target not met; no incoming credits"]; return; }
    const req = (target * (C0 - removedC + N) - (P0 - removedP)) / N;
    const key = req > 4 ? "Unreachable (> 4.00)" : req <= 0 ? "No additional positive grade-point requirement" : "Reachable";
    out.innerHTML = "";
    const b = document.createElement("b"); b.className = "num"; b.textContent = fmt(Math.max(0, req));
    out.append(d.required + " (" + Math.round(N) + " " + d.ects + "): ", b, " · " + d.fz[key]);
    out.style.color = req > 4 ? "var(--err)" : "";
  }

  root.addEventListener("input", render);
  root.addEventListener("change", render);
  render();

  $("tg-verify").addEventListener("click", async () => {
    const st = state();
    const body = new FormData();
    body.append("target", $("tg").value);
    body.append("credits", String(st.incoming));
    body.append("repeats", st.repeats.join(","));
    body.append("__RequestVerificationToken", document.querySelector("input[name=__RequestVerificationToken]").value);
    const list = $("tg-server");
    list.innerHTML = "";
    try {
      const res = await fetch("/Student/TargetGpa", { method: "POST", body, credentials: "same-origin" });
      const json = await res.json();
      if (!res.ok) throw new Error(json.error || res.statusText);
      json.forEach(r => {
        const li = document.createElement("li");
        const left = document.createElement("span"); left.textContent = d.sc[r.scenario] || r.scenario;
        const right = document.createElement("span"); right.className = "when num";
        right.textContent = (r.requiredIncomingGpa == null ? "–" : fmt(Math.max(0, r.requiredIncomingGpa))) + " · " + (d.fz[r.feasibility] || r.feasibility);
        li.append(left, right); list.append(li);
      });
    } catch (e) {
      const li = document.createElement("li"); li.style.color = "var(--err)"; li.textContent = e.message; list.append(li);
    }
  });
})();
