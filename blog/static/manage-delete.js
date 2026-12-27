(() => {
  const dialog = document.getElementById('delete-post-dialog');
  if (!dialog) return;
  const title = document.getElementById('delete-post-name');
  const cancel = document.getElementById('delete-post-cancel');
  const confirm = document.getElementById('delete-post-confirm');
  let form = null;

  document.querySelectorAll('.delete-post-trigger').forEach(button => {
    button.addEventListener('click', () => {
      form = button.closest('form');
      title.textContent = button.dataset.deleteTitle;
      dialog.showModal();
      cancel.focus();
    });
  });
  cancel.addEventListener('click', () => dialog.close());
  dialog.addEventListener('close', () => { form = null; });
  confirm.addEventListener('click', () => {
    if (!form) return;
    confirm.disabled = true;
    form.requestSubmit();
  });
})();
