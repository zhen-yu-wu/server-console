(() => {
  const menu = document.querySelector(".quick-menu");
  const toggle = document.getElementById("quick-toggle");
  const actions = document.getElementById("quick-actions");
  function expand(open) {
    toggle.setAttribute("aria-expanded", String(open));
    toggle.setAttribute("aria-label", open ? "收起快捷菜单" : "展开快捷菜单");
    actions.inert = !open;
  }
  toggle.addEventListener("click", () => expand(actions.inert));
  actions.addEventListener("click", event => {
    if (event.target.closest("a, button")) {
      toggle.focus({preventScroll:true});
      expand(false);
    }
  }, true);
  document.getElementById("quick-top").addEventListener("click", () => {
    window.scrollTo({top:0, behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth"});
  });
  document.addEventListener("pointerdown", event => {
    if (!menu.contains(event.target)) expand(false);
  });
  document.addEventListener("focusin", event => {
    if (!menu.contains(event.target)) expand(false);
  });
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && !actions.inert) {
      expand(false);
      toggle.focus({preventScroll:true});
    }
  });
  menu.hidden = false;
})();
