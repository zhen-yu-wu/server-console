(() => {
  const key = "blog.appearance";
  const system = matchMedia("(prefers-color-scheme: dark)");
  const root = document.documentElement;
  const bar = document.querySelector('meta[name="theme-color"]');
  let preference;
  try {
    preference = localStorage.getItem(key);
  } catch {
    // Manual switching still works if browser storage is disabled.
  }

  function apply() {
    const dark = preference ? preference === "dark" : system.matches;
    root.dataset.theme = dark ? "dark" : "light";
    bar.content = dark ? "#17191c" : "#ffffff";
    const button = document.getElementById("theme-toggle");
    if (button) {
      button.title = dark ? "切换到浅色模式" : "切换到深色模式";
      button.setAttribute("aria-label", button.title);
    }
  }

  // Set the palette before the first paint.
  apply();
  system.addEventListener("change", apply);
  window.addEventListener("storage", event => {
    if (event.key === key || event.key === null) {
      preference = event.newValue;
      apply();
    }
  });
  document.addEventListener("DOMContentLoaded", () => {
    const button = document.getElementById("theme-toggle");
    apply();
    button.hidden = false;
    button.addEventListener("click", () => {
      preference = root.dataset.theme === "dark" ? "light" : "dark";
      apply();
      try {
        localStorage.setItem(key, preference);
      } catch {
        // Keep the choice for this page.
      }
    });
  });
})();
