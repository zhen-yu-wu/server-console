(() => {
  const toggle = document.querySelector(".search-toggle");
  const form = document.getElementById("article-search");
  const field = form.elements.namedItem("q");

  function setExpanded(open) {
    toggle.setAttribute("aria-expanded", String(open));
    toggle.setAttribute("aria-label", open ? "收起搜索" : "展开搜索");
  }

  // Keep the active filter visible on result pages without opening the keyboard.
  setExpanded(Boolean(field.value));
  toggle.hidden = false;
  toggle.addEventListener("click", () => {
    toggle.classList.add('interactive');
    const open = toggle.getAttribute("aria-expanded") !== "true";
    setExpanded(open);
    if (open) field.focus();
  });
  form.addEventListener("keydown", event => {
    if (event.key === "Escape" && !event.isComposing && toggle.getClientRects().length) {
      event.preventDefault();
      setExpanded(false);
      toggle.focus();
    }
  });
})();
