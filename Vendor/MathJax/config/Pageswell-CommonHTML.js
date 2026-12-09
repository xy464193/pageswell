/* Pageswell local runtime profile for MathJax 2.7.5. */
(function (HUB) {
  function restrictRenderer() {
    var c = HUB.config;
    c.menuSettings.renderer = "CommonHTML";
    c.menuSettings.showRenderer = false;
    c.menuSettings.showFontMenu = false;
    c.jax = c.jax.filter(function (name) { return name.indexOf("output/") !== 0; });
    // Restore both outputs after an old menu cookie reordered the list.
    c.jax.unshift("output/CommonHTML", "output/PreviewHTML");
    if (MathJax.Menu && MathJax.Menu.menu) {
      MathJax.Menu.menu.FindId("Settings", "Renderer").hidden = true;
      MathJax.Menu.menu.FindId("Settings", "FontPrefs").hidden = true;
    }
  }
  HUB.Config({ menuSettings: { renderer: "CommonHTML", showRenderer: false, showFontMenu: false }, MathMenu: { showRenderer: false, showFontMenu: false } });
  HUB.Register.StartupHook("End Cookie", restrictRenderer);
  HUB.Register.StartupHook("MathMenu Ready", restrictRenderer);
  restrictRenderer();
})(MathJax.Hub);
MathJax.Ajax.loadComplete("[MathJax]/config/Pageswell-CommonHTML.js");
