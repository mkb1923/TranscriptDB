// TranscriptDB UI behaviour: theme, navigation drawer, confirmations, count-up numbers, table filter, small helpers.
(function () {
  "use strict";
  const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const lang = document.documentElement.lang || "tr";
  const nf = (v, d = 2) => new Intl.NumberFormat(lang, { minimumFractionDigits: d, maximumFractionDigits: d }).format(v);
  window.TDB = { $, $$, nf, lang };

  // theme toggle
  $$("[data-theme-toggle]").forEach(b => b.addEventListener("click", () => {
    const next = document.documentElement.getAttribute("data-theme") === "dark" ? "light" : "dark";
    document.documentElement.setAttribute("data-theme", next);
    try { localStorage.setItem("tdb-theme", next); } catch (e) { }
    document.dispatchEvent(new CustomEvent("tdb:theme"));
  }));

  // mobile navigation drawer
  $$("[data-menu]").forEach(b => b.addEventListener("click", () => document.body.classList.toggle("nav-open")));
  document.addEventListener("click", e => {
    if (document.body.classList.contains("nav-open") && !e.target.closest(".side,[data-menu]")) document.body.classList.remove("nav-open");
  });

  // confirmation dialog for destructive or official actions: <form data-confirm="text">
  const dlg = $("#confirm-dialog");
  $$("form[data-confirm]").forEach(f => f.addEventListener("submit", e => {
    if (f.dataset.confirmed === "1" || !dlg) return;
    e.preventDefault();
    $("#confirm-text", dlg).textContent = f.dataset.confirm;
    dlg.showModal();
    $("#confirm-ok", dlg).onclick = () => {
      dlg.close(); f.dataset.confirmed = "1";
      if (e.submitter && e.submitter.name) { const h = document.createElement("input"); h.type = "hidden"; h.name = e.submitter.name; h.value = e.submitter.value; f.appendChild(h); }
      f.submit();
    };
  }));
  $$("[data-close-dialog]").forEach(b => b.addEventListener("click", () => b.closest("dialog").close()));
  $$("[data-open-dialog]").forEach(b => b.addEventListener("click", () => {
    const d = document.getElementById(b.dataset.openDialog);
    if (!d) return;
    // copy data-set-* attributes of the button into the dialog's fields (e.g. which enrollment a correction is for)
    Object.keys(b.dataset).filter(k => k.startsWith("set")).forEach(k => {
      const name = k.slice(3).replace(/^./, c => c.toLowerCase());
      d.querySelectorAll(`[name="${name}"],[data-field="${name}"]`).forEach(field => {
        if ("value" in field && field.tagName !== "SPAN" && field.tagName !== "B") field.value = b.dataset[k]; else field.textContent = b.dataset[k];
      });
    });
    d.showModal();
  }));

  // count-up animation for KPI numbers: <span data-count="3.42" data-dec="2">
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  $$("[data-count]").forEach(el => {
    const target = parseFloat(el.dataset.count), dec = parseInt(el.dataset.dec || "0", 10);
    if (isNaN(target)) return;
    if (reduce) { el.textContent = nf(target, dec); return; }
    const t0 = performance.now(), dur = 900;
    const step = t => { const p = Math.min(1, (t - t0) / dur), k = 1 - Math.pow(1 - p, 3); el.textContent = nf(target * k, dec); if (p < 1) requestAnimationFrame(step); };
    requestAnimationFrame(step);
  });

  // client-side table filter: <input data-filter="#table-id">
  $$("[data-filter]").forEach(inp => inp.addEventListener("input", () => {
    const q = inp.value.trim().toLocaleLowerCase(lang);
    $$(inp.dataset.filter + " tbody tr").forEach(tr => { tr.hidden = !!q && !tr.textContent.toLocaleLowerCase(lang).includes(q); });
  }));

  // "select all" checkboxes: <input type=checkbox data-check-all="name">
  $$("[data-check-all]").forEach(c => c.addEventListener("change", () =>
    $$(`input[name="${c.dataset.checkAll}"]`).forEach(x => { if (!x.disabled) x.checked = c.checked; })));

  // attendance quick fill: <button type=button data-fill="Present" data-target="#form">
  $$("[data-fill]").forEach(b => b.addEventListener("click", () => $$(`${b.dataset.target} select`).forEach(s => { s.value = b.dataset.fill; })));

  // success messages fade after a while (errors stay)
  $$(".flash.ok").forEach(f => setTimeout(() => { f.style.transition = "opacity .6s"; f.style.opacity = "0"; setTimeout(() => { f.hidden = true; }, 700); }, 6000));

  // auto-submit selects: <select data-autosubmit>
  $$("select[data-autosubmit]").forEach(s => s.addEventListener("change", () => s.form.submit()));
})();
