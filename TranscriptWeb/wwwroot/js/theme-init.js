// Runs in <head> before first paint: apply the saved theme (or the system preference) without a flash.
(function () {
  try {
    var t = localStorage.getItem("tdb-theme");
    if (!t) t = window.matchMedia && matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
    document.documentElement.setAttribute("data-theme", t);
  } catch (e) { document.documentElement.setAttribute("data-theme", "light"); }
})();
