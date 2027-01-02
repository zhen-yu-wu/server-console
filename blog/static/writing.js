(() => {
  const form = document.querySelector("[data-editor]");
  const tools = form.querySelector(".writing-tools");
  const focus = tools.querySelector("[data-focus]");
  const state = tools.querySelector("[data-save-state]");
  const discard = tools.querySelector(".discard-backup");
  const undo = tools.querySelector("[data-undo]");
  const redo = tools.querySelector("[data-redo]");
  const fields = form.elements;
  const body = fields.body;
  const keys = ["title", "category", "summary", "body", "visibility", "markdown_theme"];
  const snapshot = () => Object.fromEntries(keys.map(key => [key, fields.namedItem(key).value]));
  const same = (a, b) => keys.every(key => a[key] === b[key]);
  const savedUrl = new URL(location.href);
  savedUrl.searchParams.delete("resume");
  const initial = snapshot();
  let saved = initial;
  let previous = initial;
  let dirtySince = 0, timer, pending, leaving = false, applying = false;
  let group = "", lastEdit = 0, selection;
  const past = [], future = [];
  tools.hidden = false;

  function setFocus(on) {
    form.classList.toggle("writing-focus", on);
    focus.setAttribute("aria-pressed", String(on));
    focus.title = on ? "退出全屏" : "全屏写作";
    focus.setAttribute("aria-label", focus.title);
    focus.querySelector("span").textContent = on ? "退出" : "全屏";
    focus.querySelector("path").setAttribute("d", on
      ? "M4 10h6V4m4 0v6h6m0 4h-6v6m-4 0v-6H4"
      : "M4 10V4h6m4 0h6v6m0 4v6h-6m-4 0H4v-6");
    if (on && body.getClientRects().length) body.focus({preventScroll:true});
  }
  function exitFocus() {
    if (document.fullscreenElement === form) document.exitFullscreen().catch(() => {});
    setFocus(false);
  }
  focus.onclick = () => {
    if (form.classList.contains("writing-focus")) return exitFocus();
    setFocus(true);
    // Keep the viewport layout on browsers without native fullscreen.
    if (document.fullscreenEnabled) form.requestFullscreen().catch(() => {});
  };
  document.addEventListener("fullscreenchange", () => {
    if (!document.fullscreenElement) setFocus(false);
  });
  form.addEventListener("invalid", event => {
    exitFocus();
    if (event.target.closest("details")) event.target.closest("details").open = true;
  }, true);

  function status(text, failed = false) {
    state.textContent = text;
    state.classList.toggle("failed", failed);
  }
  function schedule() {
    clearTimeout(timer);
    status("等待保存…");
    dirtySince ||= Date.now();
    timer = setTimeout(() => persist(), Math.min(900, dirtySince + 5000 - Date.now()));
  }
  async function persist(remove = false) {
    clearTimeout(timer);
    if (pending || leaving) return;
    dirtySince = 0;
    const values = snapshot();
    if (!remove && same(saved, values)) {
      status(fields.revision.value === "0" ? "自动保存已开启" : "已自动保存");
      return;
    }
    const data = new FormData(form);
    if (remove) data.set("discard", "1");
    status("保存中…");
    discard.disabled = true;
    pending = fetch(form.dataset.backupUrl, {method:"POST", body:data, signal:AbortSignal.timeout(15000)})
      .then(async response => {
        if (response.redirected) throw new Error("登录过期，未保存");
        const result = await response.json();
        if (!response.ok) throw new Error(result.error || "备份失败");
        fields.revision.value = result.revision;
        if (remove) {
          leaving = true;
          location.replace(savedUrl);
          return;
        }
        saved = values;
        const url = new URL(savedUrl);
        url.searchParams.set("resume", fields.backup_token.value);
        window.history.replaceState(null, "", url);
        discard.hidden = false;
        status("已自动保存 " + new Date().toLocaleTimeString("zh-CN", {hour12:false}));
      })
      .catch(error => {
        status(error.message.includes("其他窗口") || error.message.includes("登录过期")
          ? error.message : "保存失败，Ctrl+S 重试", true);
      })
      .finally(() => {
        pending = null;
        discard.disabled = false;
        if (!leaving && !same(values, snapshot())) schedule();
      });
    return pending;
  }
  discard.onclick = () => {
    if (confirm("丢弃这份自动备份和当前修改？已正式保存的文章不会改变。")) persist(true);
  };
  document.addEventListener("visibilitychange", () => {
    if (document.hidden && !same(saved,snapshot())) persist();
  });
  window.addEventListener("online", () => persist());
  window.addEventListener("beforeunload", event => {
    if (!leaving && (pending || !same(saved,snapshot()))) {
      event.preventDefault();
      event.returnValue = true;
    }
  });
  form.addEventListener("submit", event => {
    if (event.defaultPrevented) return;
    clearTimeout(timer);
    if (pending) {
      event.preventDefault();
      const button = event.submitter;
      pending.then(() => {
        if (!leaving && form.reportValidity()) {
          leaving = true;
          const action = document.createElement("input");
          action.type = "hidden";
          action.name = "action";
          action.value = button?.value || "draft";
          form.append(action);
          HTMLFormElement.prototype.submit.call(form);
        }
      });
    } else {
      leaving = true;
    }
  });
  window.addEventListener("pageshow", () => { leaving = false; });

  function cursor(field) {
    return {start:field.selectionStart, end:field.selectionEnd, scroll:field.scrollTop};
  }
  form.addEventListener("beforeinput", event => {
    selection = cursor(event.target);
  });
  function buttons() {
    undo.disabled = !past.length;
    redo.disabled = !future.length;
  }
  form.addEventListener("input", event => {
    if (applying || !keys.includes(event.target.name)) return;
    const values = snapshot();
    if (same(previous,values)) return;
    const now = Date.now();
    const type = event.inputType || "";
    const next = event.target.name + type;
    const typing = ["insertText","deleteContentBackward","deleteContentForward","insertCompositionText"].includes(type);
    if (!typing || group !== next || now-lastEdit > 650) {
      past.push({values:previous, key:event.target.name, selection});
      if (past.length > 60) past.shift();
    }
    selection = null;
    group = typing ? next : "";
    lastEdit = now;
    previous = values;
    future.length = 0;
    buttons();
    schedule();
  });
  function step(from, to) {
    if (!from.length || body.readOnly) return;
    const item = from.pop();
    const field = fields.namedItem(item.key);
    to.push({values:previous, key:item.key, selection:cursor(field)});
    applying = true;
    field.value = item.values[item.key];
    if (field instanceof RadioNodeList) {
      [...field].find(input => input.checked).dispatchEvent(new Event("change",{bubbles:true}));
    } else {
      field.dispatchEvent(new Event("input",{bubbles:true}));
      if (field.getClientRects().length) field.focus({preventScroll:true});
      if (item.selection) {
        field.setSelectionRange(item.selection.start,item.selection.end);
        field.scrollTop = item.selection.scroll;
      }
    }
    applying = false;
    previous = snapshot();
    group = "";
    buttons();
    schedule();
  }
  undo.onclick = () => step(past, future);
  redo.onclick = () => step(future, past);
  document.addEventListener("keydown", event => {
    if (event.isComposing || event.altKey) return;
    if (event.key === "Escape" && form.classList.contains("writing-focus")) exitFocus();
    if (!(event.ctrlKey || event.metaKey)) return;
    const key = event.key.toLowerCase();
    if (!["z","y","s"].includes(key)) return;
    event.preventDefault();
    if (key === "s") persist();
    else if (key === "y" || event.shiftKey) redo.click();
    else undo.click();
  });
})();
