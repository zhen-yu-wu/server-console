(() => {
  const panel = document.getElementById("history-jump");
  if (!panel) return;
  document.querySelectorAll("[data-jump]").forEach(button => {
    button.addEventListener("click", () => panel.showModal());
  });
  panel.addEventListener("click", event => {
    const link = event.target.closest("a");
    if (link) {
      const target = document.getElementById(link.hash.slice(1));
      if (target instanceof HTMLDetailsElement) target.open = true;
      panel.close();
    } else if (event.target === panel) {
      panel.close();
    }
  });
})();

(() => {
  const dialog = document.getElementById("milestone-editor");
  if (!dialog) return;
  const form = dialog.querySelector("form");
  const fields = form.elements;
  function show(button) {
    form.reset();
    const row = button?.closest(".milestone");
    fields.namedItem("id").value = button?.dataset.editMilestone || "";
    if (row) {
      fields.day.value = row.querySelector("time").dateTime;
      fields.namedItem("title").value = row.querySelector(".history-title").textContent;
      fields.note.value = row.querySelector(".milestone-note")?.textContent || "";
      fields.private.checked = button.dataset.private === "1";
    }
    dialog.querySelector("h2").textContent = row ? "编辑重要事项" : "添加重要事项";
    dialog.querySelector("[value=delete]").hidden = !row;
    dialog.showModal();
  }
  document.querySelectorAll("[data-new-milestone]").forEach(button => {
    button.addEventListener("click", () => show());
  });
  document.querySelectorAll("[data-edit-milestone]").forEach(button => {
    button.addEventListener("click", () => show(button));
  });
  dialog.querySelector("header button").onclick = () => dialog.close();
  form.addEventListener("submit", event => {
    if (event.submitter?.value === "delete" && !confirm("确定删除这条重要事项？")) {
      event.preventDefault();
    }
  });
})();
