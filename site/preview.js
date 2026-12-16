const screenLink = document.querySelector('.showcase .screen');
const screenshot = screenLink.querySelector('img');
const choices = document.querySelectorAll('.showcase .switch a');
const expand = document.querySelector('.showcase .expand');
const dialog = document.querySelector('dialog');
const comparison = document.querySelector('.comparison');
const enlargeComparison = comparison.querySelector('.expand');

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

function enableComparison(figure) {
  const slider = figure.querySelector('input');
  const [lightImage, darkImage] = figure.querySelectorAll('img');
  const divider = figure.querySelector('.divider');
  const presets = figure.querySelectorAll('.switch button');
  function render() {
    const light = slider.valueAsNumber;
    figure.style.setProperty('--light', light + '%');
    slider.setAttribute('aria-valuetext', light + '% light, ' + (100 - light) + '% dark');
    lightImage.setAttribute('aria-hidden', light === 0);
    darkImage.setAttribute('aria-hidden', light === 100);
    divider.hidden = light === 0 || light === 100;
    for (const button of presets) {
      button.setAttribute('aria-pressed', button.value === '50' ? !divider.hidden : button.value === slider.value);
    }
  }
  for (const button of presets) {
    button.addEventListener('click', () => {
      slider.value = button.value;
      render();
    });
  }
  slider.addEventListener('input', render);
  slider.hidden = false;
  figure.querySelector('figcaption').hidden = false;
  render();
}

enableComparison(comparison);
document.querySelector('.drag-hint').hidden = false;
enlargeComparison.hidden = !dialog.showModal;

if (dialog.showModal) {
  for (const link of [expand, ...document.querySelectorAll('.screen')]) {
    link.addEventListener('click', (event) => {
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      dialog.append((link.querySelector('img') ?? screenshot).cloneNode());
      dialog.showModal();
    });
  }
  enlargeComparison.addEventListener('click', () => {
    const preview = comparison.cloneNode(true);
    preview.querySelector('.expand').remove();
    enableComparison(preview);
    dialog.append(preview);
    dialog.showModal();
  });
  dialog.addEventListener('click', (event) => {
    if (event.target === dialog) dialog.close();
  });
  dialog.addEventListener('close', () => {
    const slider = dialog.querySelector('input');
    if (slider) {
      const original = comparison.querySelector('input');
      original.value = slider.value;
      original.dispatchEvent(new Event('input'));
    }
    dialog.querySelector('.comparison, img').remove();
  });
}
