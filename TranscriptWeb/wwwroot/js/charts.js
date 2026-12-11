// TranscriptDB charts: dependency-free SVG charts fed by JSON that the server renders from database rows.
// Usage: <div class="chart" data-chart="line|bar|hbar|donut|ring" data-src="json-script-id" data-height="260"></div>
(function () {
  "use strict";
  const NS = "http://www.w3.org/2000/svg";
  const lang = document.documentElement.lang || "tr";
  const fmt = (v, d) => v == null ? "–" : new Intl.NumberFormat(lang, { minimumFractionDigits: d, maximumFractionDigits: d }).format(v);
  const css = n => getComputedStyle(document.documentElement).getPropertyValue("--" + n).trim() || n;
  const color = c => !c ? css("c1") : c.startsWith("#") ? c : css(c);
  const el = (tag, attrs, parent) => { const e = document.createElementNS(NS, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (parent) parent.appendChild(e); return e; };
  let tip;
  const showTip = (evt, html) => {
    if (!tip) { tip = document.createElement("div"); tip.className = "tip"; document.body.appendChild(tip); }
    tip.innerHTML = html; tip.style.left = evt.clientX + "px"; tip.style.top = evt.clientY + "px"; tip.classList.add("on");
  };
  const hideTip = () => tip && tip.classList.remove("on");
  const esc = s => String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const hover = (node, html) => { node.addEventListener("mousemove", e => showTip(e, html)); node.addEventListener("mouseleave", hideTip); node.setAttribute("tabindex", "0"); node.setAttribute("aria-label", html.replace(/<[^>]+>/g, " ")); };
  const nice = (min, max) => { // round axis bounds
    if (min === max) { max = min + 1; }
    const span = max - min, step = Math.pow(10, Math.floor(Math.log10(span))) * ([1, 2, 2.5, 5, 10].find(m => span / (Math.pow(10, Math.floor(Math.log10(span))) * m) <= 5) || 10);
    return { min: Math.floor(min / step) * step, max: Math.ceil(max / step) * step, step };
  };
  const legend = (host, items) => {
    if (items.length < 2) return;
    const lg = document.createElement("div"); lg.className = "legend";
    items.forEach(s => { const sp = document.createElement("span"); sp.innerHTML = `<i style="background:${color(s.color)}"></i>${esc(s.name || s.label)}`; lg.appendChild(sp); });
    host.appendChild(lg);
  };
  const empty = (host, text) => { host.innerHTML = `<div class="empty"><small>${esc(text || host.dataset.empty || "–")}</small></div>`; };

  function axes(svg, W, H, P, y, dec, labels, xPos) {
    const g = el("g", { class: "axis" }, svg);
    for (let v = y.min; v <= y.max + 1e-9; v += y.step) {
      const yy = P.t + (H - P.t - P.b) * (1 - (v - y.min) / (y.max - y.min));
      el("line", { x1: P.l, x2: W - P.r, y1: yy, y2: yy, class: "grid-line" }, g);
      el("text", { x: P.l - 8, y: yy + 4, "text-anchor": "end" }, g).textContent = fmt(v, dec);
    }
    const every = Math.ceil(labels.length / Math.max(1, Math.floor((W - P.l - P.r) / 70)));
    labels.forEach((l, i) => { if (i % every === 0) el("text", { x: xPos(i), y: H - P.b + 18, "text-anchor": "middle" }, g).textContent = l; });
  }

  function line(host, d) {
    const W = host.clientWidth || 600, H = +host.dataset.height || 260, P = { t: 14, r: 16, b: 30, l: 42 };
    const all = d.series.flatMap(s => s.values).filter(v => v != null);
    if (!all.length) return empty(host, d.empty);
    const y = nice(d.min ?? Math.min(...all), d.max ?? Math.max(...all)), dec = d.dec ?? 2;
    const svg = el("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": d.title || "" }, host);
    const n = d.labels.length, xPos = i => P.l + (n === 1 ? (W - P.l - P.r) / 2 : i * (W - P.l - P.r) / (n - 1));
    const yPos = v => P.t + (H - P.t - P.b) * (1 - (v - y.min) / (y.max - y.min));
    axes(svg, W, H, P, y, dec, d.labels, xPos);
    if (d.ref != null) { el("line", { x1: P.l, x2: W - P.r, y1: yPos(d.ref.value), y2: yPos(d.ref.value), class: "ref" }, svg); el("text", { x: W - P.r, y: yPos(d.ref.value) - 6, "text-anchor": "end", class: "val" }, svg).textContent = d.ref.label; }
    d.series.forEach((s, si) => {
      const c = color(s.color || "c" + (si + 1)), pts = s.values.map((v, i) => v == null ? null : [xPos(i), yPos(v)]).filter(Boolean);
      if (!pts.length) return;
      const path = pts.map((p, i) => (i ? "L" : "M") + p[0].toFixed(1) + " " + p[1].toFixed(1)).join(" ");
      if (s.area) {
        const grad = "g" + Math.random().toString(36).slice(2);
        const defs = el("defs", {}, svg), lg = el("linearGradient", { id: grad, x1: 0, x2: 0, y1: 0, y2: 1 }, defs);
        el("stop", { offset: "0", "stop-color": c, "stop-opacity": ".35" }, lg); el("stop", { offset: "1", "stop-color": c, "stop-opacity": "0" }, lg);
        el("path", { d: `${path} L${pts[pts.length - 1][0]} ${H - P.b} L${pts[0][0]} ${H - P.b} Z`, fill: `url(#${grad})` }, svg);
      }
      const p = el("path", { d: path, class: "line draw", stroke: c }, svg);
      requestAnimationFrame(() => p.style.setProperty("--len", Math.ceil(p.getTotalLength())));
      s.values.forEach((v, i) => { if (v == null) return; const dot = el("circle", { cx: xPos(i), cy: yPos(v), r: 4.5, fill: c, class: "dot" }, svg); hover(dot, `<b>${esc(d.labels[i])}</b> · ${esc(s.name)}: ${fmt(v, dec)}`); });
    });
    legend(host, d.series.map((s, i) => ({ name: s.name, color: s.color || "c" + (i + 1) })));
  }

  function bar(host, d) {
    const W = host.clientWidth || 600, H = +host.dataset.height || 260, P = { t: 18, r: 10, b: 34, l: 42 };
    const all = d.series.flatMap(s => s.values).filter(v => v != null);
    if (!all.length) return empty(host, d.empty);
    const y = nice(Math.min(0, d.min ?? 0), d.max ?? Math.max(...all)), dec = d.dec ?? 0;
    const svg = el("svg", { viewBox: `0 0 ${W} ${H}`, role: "img" }, host);
    const n = d.labels.length, band = (W - P.l - P.r) / n, k = d.series.length, bw = Math.min(38, band * 0.72 / k);
    const xPos = i => P.l + band * i + band / 2, yPos = v => P.t + (H - P.t - P.b) * (1 - (v - y.min) / (y.max - y.min));
    axes(svg, W, H, P, y, dec, d.labels, xPos);
    d.series.forEach((s, si) => s.values.forEach((v, i) => {
      if (v == null) return;
      const x = xPos(i) - (k * bw) / 2 + si * bw, h = yPos(y.min) - yPos(v);
      const c = color((d.colors && d.colors[i]) || s.color || "c" + (si + 1));
      const r = el("rect", { x: x + 1, y: yPos(v), width: bw - 2, height: Math.max(0, h), rx: 5, fill: c, class: "bar-rect grow-y" }, svg);
      r.style.animationDelay = (i * 40) + "ms";
      hover(r, `<b>${esc(d.labels[i])}</b>${k > 1 ? " · " + esc(s.name) : ""}: ${fmt(v, dec)}`);
      if (d.showValues) el("text", { x: x + bw / 2, y: yPos(v) - 5, "text-anchor": "middle", class: "val" }, svg).textContent = fmt(v, dec);
    }));
    if (d.ref != null) el("line", { x1: P.l, x2: W - P.r, y1: yPos(d.ref.value), y2: yPos(d.ref.value), class: "ref" }, svg);
    legend(host, d.series.map((s, i) => ({ name: s.name, color: s.color || "c" + (i + 1) })));
  }

  function hbar(host, d) {
    if (!d.items.length) return empty(host, d.empty);
    const W = host.clientWidth || 500, row = 30, P = { l: Math.min(170, W * 0.36), r: 56 }, H = d.items.length * row + 8;
    const max = d.max ?? Math.max(...d.items.map(x => x.value)), dec = d.dec ?? 0;
    const svg = el("svg", { viewBox: `0 0 ${W} ${H}`, role: "img" }, host);
    d.items.forEach((it, i) => {
      const y = i * row + 4, w = max > 0 ? (W - P.l - P.r) * it.value / max : 0;
      el("text", { x: P.l - 10, y: y + 16, "text-anchor": "end", class: "val" }, svg).textContent = it.label;
      el("rect", { x: P.l, y: y + 4, width: W - P.l - P.r, height: 16, rx: 8, fill: css("surface-3") }, svg);
      const r = el("rect", { x: P.l, y: y + 4, width: Math.max(0, w), height: 16, rx: 8, fill: color(it.color || "c1"), class: "grow-x" }, svg);
      r.style.animationDelay = (i * 50) + "ms";
      hover(r, `<b>${esc(it.label)}</b>: ${fmt(it.value, dec)}${it.note ? " · " + esc(it.note) : ""}`);
      el("text", { x: P.l + Math.max(0, w) + 8, y: y + 17, class: "val" }, svg).textContent = fmt(it.value, dec) + (d.suffix || "");
    });
  }

  function donut(host, d) {
    const items = d.items.filter(x => x.value > 0), total = items.reduce((a, b) => a + b.value, 0);
    if (!total) return empty(host, d.empty);
    const S = +host.dataset.height || 210, R = S / 2 - 6, r = R * 0.62, cx = S / 2, cy = S / 2;
    const wrap = document.createElement("div"); wrap.className = "ring"; wrap.style.width = S + "px"; wrap.style.margin = "0 auto"; host.appendChild(wrap);
    const svg = el("svg", { viewBox: `0 0 ${S} ${S}`, width: S, height: S, role: "img" }, wrap);
    let a0 = -Math.PI / 2;
    items.forEach((it, i) => {
      const a1 = a0 + (it.value / total) * Math.PI * 2, large = a1 - a0 > Math.PI ? 1 : 0, gap = items.length > 1 ? 0.012 : 0;
      const p = (rad, a) => [cx + rad * Math.cos(a), cy + rad * Math.sin(a)];
      const [x0, y0] = p(R, a0 + gap), [x1, y1] = p(R, a1 - gap), [x2, y2] = p(r, a1 - gap), [x3, y3] = p(r, a0 + gap);
      const path = items.length === 1 ? `M${cx} ${cy - R} A${R} ${R} 0 1 1 ${cx - 0.01} ${cy - R} L${cx - 0.01} ${cy - r} A${r} ${r} 0 1 0 ${cx} ${cy - r} Z`
        : `M${x0} ${y0} A${R} ${R} 0 ${large} 1 ${x1} ${y1} L${x2} ${y2} A${r} ${r} 0 ${large} 0 ${x3} ${y3} Z`;
      const seg = el("path", { d: path, fill: color(it.color || "c" + (i + 1)), class: "bar-rect" }, svg);
      seg.style.animation = `pop .5s ${i * 60}ms both`;
      hover(seg, `<b>${esc(it.label)}</b>: ${fmt(it.value, 0)} (${fmt(it.value / total * 100, 0)}%)`);
      a0 = a1;
    });
    if (d.center) { const c = document.createElement("div"); c.className = "ring-c"; c.innerHTML = `<b>${esc(d.center.value)}</b><small class="muted">${esc(d.center.label || "")}</small>`; wrap.appendChild(c); }
    legend(host, items.map((x, i) => ({ label: `${x.label} · ${fmt(x.value, 0)}`, color: x.color || "c" + (i + 1) })));
  }

  function ring(host, d) {
    const S = +host.dataset.height || 170, R = S / 2 - 10, C = 2 * Math.PI * R, p = Math.max(0, Math.min(1, (d.value || 0) / d.max));
    const wrap = document.createElement("div"); wrap.className = "ring"; wrap.style.width = S + "px"; wrap.style.margin = "0 auto"; host.appendChild(wrap);
    const svg = el("svg", { viewBox: `0 0 ${S} ${S}`, width: S, height: S, role: "img", "aria-label": d.label || "" }, wrap);
    el("circle", { cx: S / 2, cy: S / 2, r: R, fill: "none", stroke: css("surface-3"), "stroke-width": 12 }, svg);
    const arc = el("circle", { cx: S / 2, cy: S / 2, r: R, fill: "none", stroke: color(d.color || "c1"), "stroke-width": 12, "stroke-linecap": "round", transform: `rotate(-90 ${S / 2} ${S / 2})`, "stroke-dasharray": C, "stroke-dashoffset": C }, svg);
    arc.style.transition = "stroke-dashoffset 1.2s cubic-bezier(.2,.7,.2,1)";
    requestAnimationFrame(() => requestAnimationFrame(() => arc.setAttribute("stroke-dashoffset", C * (1 - p))));
    const c = document.createElement("div"); c.className = "ring-c";
    c.innerHTML = `<b>${d.text != null ? esc(d.text) : fmt(d.value, d.dec ?? 0)}</b><small class="muted">${esc(d.label || "")}</small>`;
    wrap.appendChild(c);
  }

  const kinds = { line, bar, hbar, donut, ring };
  function render(host) {
    const src = document.getElementById(host.dataset.src);
    if (!src) return;
    host.innerHTML = "";
    try { kinds[host.dataset.chart](host, JSON.parse(src.textContent)); } catch (e) { console.error(e); empty(host, "chart error"); }
  }
  const renderAll = () => document.querySelectorAll(".chart[data-chart]").forEach(render);
  window.TDBCharts = { render, renderAll };
  renderAll();
  document.addEventListener("tdb:theme", renderAll);
  let t; window.addEventListener("resize", () => { clearTimeout(t); t = setTimeout(renderAll, 200); });
})();
