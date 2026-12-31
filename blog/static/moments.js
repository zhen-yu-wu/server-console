const timeline = document.querySelector("#timeline");
const viewer = document.querySelector("#viewer");
const [closeView, prev, next] = viewer.querySelectorAll("button");
let photos = [], index = 0;
function showPhoto(i) {
  index = (i + photos.length) % photos.length;
  viewer.querySelector("img").src = photos[index].href;
  prev.hidden = next.hidden = photos.length < 2;
}
closeView.onclick = () => viewer.close();
prev.onclick = () => showPhoto(index - 1);
next.onclick = () => showPhoto(index + 1);
viewer.onclick = e => { if (e.target === viewer) viewer.close(); };
viewer.onkeydown = e => {
  if (e.key === "ArrowLeft") prev.click();
  if (e.key === "ArrowRight") next.click();
};
let startX;
viewer.ontouchstart = e => { startX = e.touches[0].clientX; };
viewer.ontouchend = e => {
  const dx = e.changedTouches[0].clientX - startX;
  if (Math.abs(dx) > 50) showPhoto(index - Math.sign(dx));
};
timeline.onclick = e => {
  const link = e.target.closest(".photos a");
  if (link) {
    e.preventDefault();
    photos = [...link.parentElement.children];
    showPhoto(photos.indexOf(link));
    viewer.showModal();
  }
  if (e.target.matches(".edit")) {
    const menu = e.target.closest("details");
    menu.open = false;
    menu.querySelector("summary").focus();
    compose(e.target);
  }
};

document.addEventListener("click", event => {
  const menu = timeline.querySelector("details[open]");
  if (menu && !menu.contains(event.target)) menu.open = false;
});
timeline.addEventListener("keydown", event => {
  const menu = event.target.closest("details[open]");
  if (menu && event.key === "Escape") {
    menu.open = false;
    menu.querySelector("summary").focus();
  }
});
timeline.addEventListener("submit", event => {
  if (event.submitter?.value === "delete" && !confirm("确定删除这条动态？")) {
    event.preventDefault();
  }
});

const more = document.querySelector("#more");
if (more && "IntersectionObserver" in window) {
  const observer = new IntersectionObserver(async ([entry]) => {
    if (!entry.isIntersecting) return;
    observer.disconnect();
    try {
      const response = await fetch(more.href);
      if (!response.ok) return;
      const page = new DOMParser().parseFromString(await response.text(), "text/html");
      timeline.append(...page.querySelectorAll(".moment"));
      const link = page.querySelector("#more");
      if (!link) return more.remove();
      more.href = link.href;
      observer.observe(more);
    } catch { /* The link still works without automatic loading. */ }
  }, {rootMargin:"180px"});
  observer.observe(more);
}

const composer = document.querySelector("#composer");
const form = composer?.querySelector("form");
const thumbs = document.querySelector("#thumbs");
function addPhoto(url) {
  const button = document.createElement("button");
  button.type = "button";
  button.title = "移除图片";
  button.onclick = () => button.remove();
  const img = new Image();
  img.src = url;
  img.alt = "移除图片";
  const input = document.createElement("input");
  input.type = "hidden";
  input.name = "photo";
  input.value = url.split("/").pop();
  button.append(img, input);
  thumbs.append(button);
}
function compose(edit) {
  form.reset();
  thumbs.replaceChildren();
  const data = edit?.dataset || {};
  form.elements.namedItem("id").value = data.id || "";
  form.elements.body.value = data.body || "";
  form.elements.tag.value = data.tag || "";
  form.elements.private.checked = data.private === "1";
  form.elements.pinned.checked = data.pinned === "1";
  form.querySelector("output").value = "";
  form.querySelector("h2").textContent = edit ? "编辑动态" : "发布动态";
  form.querySelector("[value=save]").textContent = edit ? "保存" : "发布";
  edit?.closest(".moment").querySelectorAll(".photos a").forEach(a => addPhoto(a.href));
  composer.showModal();
  form.elements.body.focus();
  form.elements.body.oninput();
  form.querySelector(".compose-body").scrollTop = 0;
}
if (composer) {
  document.querySelector("#compose").onclick = () => compose();
  const body = form.elements.body;
  body.oninput = () => {
    form.querySelector("#char-count").textContent = body.value.length + " / " + body.maxLength;
  };
  const picker = form.querySelector("[type=file]");
  const status = form.querySelector("output");
  const save = form.querySelector("[value=save]");
  form.querySelector("header button").onclick = () => composer.close();
  form.onsubmit = e => {
    if (picker.disabled || (!form.elements.body.value.trim() && !thumbs.childElementCount)) {
      e.preventDefault();
      status.value = "请填写内容或添加图片";
    }
  };
  picker.onchange = async () => {
    const files = [...picker.files];
    picker.value = "";
    if (files.length + thumbs.childElementCount > 9) {
      status.value = "最多添加 9 张图片";
      return;
    }
    const session = new AbortController();
    composer.addEventListener("close", () => session.abort(), {once:true});
    picker.disabled = save.disabled = true;
    status.value = "正在上传…";
    try {
      for (const file of files) {
        const data = new FormData();
        data.append("csrf_token", form.elements.csrf_token.value);
        data.append("image", file);
        const response = await fetch(form.dataset.upload, {method:"POST", body:data, signal:session.signal});
        const result = await response.json();
        if (!result.url) throw new Error(result.error);
        addPhoto(result.url);
      }
      status.value = "";
    } catch (error) {
      status.value = error.message || "上传失败，请重试";
    } finally {
      picker.disabled = save.disabled = false;
    }
  };
}
