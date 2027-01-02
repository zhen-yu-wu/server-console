const editor = document.querySelector("[data-editor]");

if (editor) {
  const category = editor.elements.namedItem("category");
  const summary = editor.elements.namedItem("summary");
  const categoryLabel = editor.querySelector(".metadata-category");
  const summaryCount = editor.querySelector(".summary-count");

  const choices = editor.querySelectorAll(".category-options button");
  const names = () => {
    const matches = category.value.matchAll(/"((?:[^",，、]|"")*)"|([^\s,，、]+)/gu);
    return [...new Set(Array.from(matches, m => (m[1]?.replaceAll('""', '"') ?? m[2]).trim()).filter(Boolean))];
  };
  const quote = name => /[\s"]/.test(name) ? '"' + name.replaceAll('"', '""') + '"' : name;
  for (const button of choices) {
    button.addEventListener("click", () => {
      const current = new Set(names());
      const name = button.textContent;
      if (!current.delete(name)) current.add(name);
      category.value = [...current].map(quote).join("，");
      category.dispatchEvent(new Event("input", {bubbles:true}));
    });
  }
  function updateMetadata() {
    const selected = names();
    categoryLabel.textContent = selected.join(" · ") || "随笔";
    category.setCustomValidity(selected.length > 10 || selected.some(s => [...s].length > 30)
      ? "最多 10 个分类，每个分类最多 30 字。" : "");
    choices.forEach(button => button.setAttribute("aria-pressed", String(selected.includes(button.textContent))));
    summaryCount.textContent = summary.value.length + " / " + summary.maxLength;
  }
  category.addEventListener("input", updateMetadata);
  summary.addEventListener("input", updateMetadata);
  updateMetadata();

  const body = editor.elements.namedItem("body");
  const csrf = editor.elements.namedItem("csrf_token");
  const preview = editor.querySelector("[data-preview]");
  const message = editor.querySelector("[data-preview-message]");
  const tabs = [...editor.querySelectorAll(".editor-tab")];
  const desktop = matchMedia("(min-width: 64rem)");
  let mode = "write";
  let timer;
  let activeRequest;

  const picker = editor.querySelector("[data-image-picker]");
  const insertImage = editor.querySelector("[data-insert-image]");
  const uploadStatus = editor.querySelector("[data-upload-status]");

  async function uploadImages(files) {
    if (!files.length || insertImage.disabled) return;
    const cursor = body.selectionEnd;
    const inserts = [];
    insertImage.disabled = true;
    body.readOnly = true;
    try {
      for (const file of files) {
        if (file.size > 8 * 1024 * 1024) throw new Error("每张图片不能超过 8 MB。");
        uploadStatus.textContent = `正在上传图片 ${inserts.length + 1} / ${files.length}…`;
        const form = new FormData();
        form.append("csrf_token", csrf.value);
        form.append("image", file);
        const response = await fetch(editor.dataset.uploadUrl, { method: "POST", body: form });
        if (response.redirected || response.status === 403) throw new Error("请重新登录后上传。");
        const result = await response.json().catch(() => null);
        if (!response.ok || !result?.url) throw new Error(result?.error || "上传失败，请检查图片大小和登录状态。");
        const alt = file.name.replace(/\.[^.]+$/, "").replace(/[\\[\]<>\r\n]/g, "").slice(0, 80) || "图片";
        inserts.push(`![${alt}](${result.url})`);
      }
      const prefix = cursor && body.value[cursor - 1] !== "\n" ? "\n\n" : "";
      const suffix = cursor < body.value.length && body.value[cursor] !== "\n" ? "\n\n" : "";
      const text = prefix + inserts.join("\n\n") + suffix;
      if (body.value.length + text.length > body.maxLength) {
        throw new Error("插入图片后正文过长，请先缩短正文。");
      }
      body.setRangeText(text, cursor, cursor, "end");
      body.dispatchEvent(new Event("input", { bubbles: true }));
      uploadStatus.textContent = "";
    } catch (error) {
      uploadStatus.textContent = error instanceof TypeError ? "网络异常，请重新上传。" : error.message;
    } finally {
      body.readOnly = false;
      insertImage.disabled = false;
      if (mode === "write" || desktop.matches) body.focus({ preventScroll: true });
    }
  }

  insertImage.addEventListener("click", () => picker.click());
  picker.addEventListener("change", () => {
    uploadImages(Array.from(picker.files));
    picker.value = "";
  });
  body.addEventListener("paste", event => {
    const images = Array.from(event.clipboardData.files).filter(file => file.type.startsWith("image/"));
    if (!images.length) return;
    event.preventDefault();
    uploadImages(images);
  });
  body.addEventListener("dragover", event => {
    if (event.dataTransfer.types.includes("Files")) event.preventDefault();
  });
  body.addEventListener("drop", event => {
    if (!event.dataTransfer.files.length) return;
    event.preventDefault();
    uploadImages(Array.from(event.dataTransfer.files));
  });
  editor.addEventListener("submit", event => {
    if (insertImage.disabled) event.preventDefault();
  });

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
