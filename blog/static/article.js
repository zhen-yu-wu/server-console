(() => {
  const button = document.getElementById('toc-toggle');
  const panel = document.getElementById('article-toc');
  const links = document.getElementById('toc-links');
  const close = document.getElementById('toc-close');
  const headings = [...document.querySelectorAll('#article-body h1, #article-body h2, #article-body h3, #article-body h4, #article-body h5, #article-body h6')]
    .filter(heading => heading.textContent.trim());
  if (!button || !panel || !links || !close || !headings.length) return;

  const levels = headings.map(heading => Number(heading.tagName.slice(1)));
  const baseLevel = Math.min(...levels);
  const items = headings.map((heading, index) => {
    if (!heading.id) heading.id = 'article-section-' + (index + 1);
    const link = document.createElement('a');
    link.href = '#' + heading.id;
    link.textContent = heading.textContent.trim();
    link.className = 'toc-link toc-depth-' + (levels[index] - baseLevel);
    links.append(link);
    return link;
  });

  function updateCurrent() {
    const offset = 100;
    let active = 0;
    for (let index = 0; index < headings.length; index += 1) {
      if (headings[index].getBoundingClientRect().top <= offset) active = index;
    }
    items.forEach((item, index) => {
      if (index === active) item.setAttribute('aria-current', 'location');
      else item.removeAttribute('aria-current');
    });
  }

  function setOpen(open, restoreFocus = false) {
    panel.hidden = !open;
    button.setAttribute('aria-expanded', String(open));
    if (open) {
      updateCurrent();
      close.focus({preventScroll:true});
    }
    if (restoreFocus) document.getElementById('quick-toggle').focus({preventScroll:true});
  }

  button.hidden = false;
  button.addEventListener('click', () => setOpen(panel.hidden));
  close.addEventListener('click', () => setOpen(false, true));
  links.addEventListener('click', event => {
    if (event.target.closest('a') && window.matchMedia('(max-width: 700px)').matches) {
      setOpen(false);
    }
  });
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && !panel.hidden) setOpen(false, true);
  });
  document.addEventListener('pointerdown', event => {
    if (!panel.hidden && !panel.contains(event.target) && !button.contains(event.target)) setOpen(false);
  });
  let framePending = false;
  window.addEventListener('scroll', () => {
    if (panel.hidden || framePending) return;
    framePending = true;
    requestAnimationFrame(() => {
      updateCurrent();
      framePending = false;
    });
  }, { passive: true });
})();
