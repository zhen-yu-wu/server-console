const editor = document.querySelector("[data-editor]");

if (editor) {
  const body = editor.elements.namedItem("body");
  const csrf = editor.elements.namedItem("csrf_token");
  const preview = editor.querySelector("[data-preview]");
  const message = editor.querySelector("[data-preview-message]");
  const tabs = [...editor.querySelectorAll(".editor-tab")];
  const desktop = matchMedia("(min-width: 64rem)");
  let mode = "write";
  let timer;
  let activeRequest;

  function showMessage(text) {
    message.textContent = text;
    message.hidden = !text;
  }

  async function renderPreview() {
    const request = new AbortController();
    activeRequest = request;
    try {
      const response = await fetch(editor.dataset.previewUrl, {
        method: "POST",
        body: new URLSearchParams({ body: body.value, csrf_token: csrf.value }),
        signal: request.signal,
      });
      if (request.signal.aborted) return;
      if (response.redirected) throw new Error("登录已过期。可先复制正文，再重新登录。");
      if (!response.ok) throw new Error("暂时无法生成预览。");
      const rendered = await response.text();
      if (request.signal.aborted) return;
      preview.innerHTML = rendered;
      showMessage("");
    } catch (error) {
      if (!request.signal.aborted) {
        showMessage(error.message || "暂时无法生成预览。");
      }
    }
  }

  function schedulePreview(delay) {
    clearTimeout(timer);
    activeRequest?.abort();
    if (mode !== "preview" && !desktop.matches) return;
    if (!body.value.trim()) {
      preview.replaceChildren();
      showMessage("输入正文后显示预览。");
      return;
    }
    timer = setTimeout(renderPreview, delay);
  }

  tabs.forEach((tab) => tab.addEventListener("click", () => {
    mode = tab.dataset.mode;
    editor.dataset.mode = mode;
    tabs.forEach((item) => item.setAttribute("aria-pressed", String(item === tab)));
    schedulePreview(0);
  }));
  const previewScroll = editor.querySelector(".editor-rendered");
  editor.querySelectorAll("[data-jump]").forEach((button) => {
    button.addEventListener("click", () => {
      const toEnd = button.dataset.jump === "end";
      if (button.dataset.pane === "source") {
        const position = toEnd ? body.value.length : 0;
        body.focus({ preventScroll: true });
        body.setSelectionRange(position, position);
        body.scrollTop = toEnd ? body.scrollHeight : 0;
      } else {
        previewScroll.scrollTop = toEnd ? previewScroll.scrollHeight : 0;
      }
    });
  });
  editor.addEventListener("submit", (event) => {
    if (event.submitter?.hasAttribute("data-confirm-withdraw") &&
        !confirm("将这篇文章转为草稿？它会从公开列表中移除。")) {
      event.preventDefault();
    }
  });
  const themes = editor.querySelectorAll('input[name="markdown_theme"]');
  themes.forEach(theme => theme.addEventListener("change", () => {
    if (theme.checked) preview.dataset.markdownTheme = theme.value;
  }));
  body.addEventListener("input", () => schedulePreview(350));
  desktop.addEventListener("change", () => schedulePreview(0));
  editor.dataset.mode = mode;
  editor.classList.add("editor-ready");
  schedulePreview(0);
}
