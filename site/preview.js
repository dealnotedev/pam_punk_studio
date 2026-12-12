const screenLink = document.querySelector('.screen');
const screenshot = screenLink.querySelector('img');
const choices = document.querySelectorAll('.switch a');
const expand = document.querySelector('.expand');
const dialog = document.querySelector('dialog');

for (const choice of choices) {
  choice.addEventListener('click', (event) => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    for (const item of choices) item.removeAttribute('aria-current');
    choice.setAttribute('aria-current', 'true');
    screenLink.href = expand.href = screenshot.src = choice.href;
    screenLink.setAttribute('aria-label', 'Enlarge ' + choice.textContent.trim() + ' screenshot');
    screenshot.alt = choice.dataset.alt;
  });
}

if (dialog.showModal) {
  for (const link of [expand, screenLink]) {
    link.addEventListener('click', (event) => {
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      dialog.append(screenshot.cloneNode());
      dialog.showModal();
    });
  }
  dialog.addEventListener('click', (event) => {
    if (event.target === dialog) dialog.close();
  });
  dialog.addEventListener('close', () => dialog.querySelector('img').remove());
}
